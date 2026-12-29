---@module 'mdview.bindings.autocmds.auto_reload'
-- Keep the buffers -- and with them the preview -- in step with files that are
-- changed behind Neovim's back (Claude or a formatter writing them, `git
-- checkout`).
--
-- Neovim only looks for such a change on `:checktime`, which it runs when it
-- gets the focus or when a buffer is entered, and it skips buffers that no
-- window shows even then: a hidden buffer, or one in another tab, stayed stale,
-- and so did the preview of it, until the buffer was entered by hand. While a
-- session runs, this module
--
--   * watches the directories of the loaded file buffers (`fs_event`) and
--     checks them shortly after something there changed -- no polling for it;
--   * checks all of them every `browser.auto_reload_ms` as a safety net for
--     what a watcher does not see (network drives, a directory swapped under it);
--   * after a reload -- from here or from Neovim itself -- pushes the document
--     into every preview room that shows it, not only the one in front.
--
-- Only a buffer without unsaved changes is reloaded: with `FileChangedShell` in
-- place the callback answers "reload" for a changed file and leaves everything
-- else (deleted, mode only, a buffer with unsaved changes) to Neovim's own
-- warning on the next focus. (With 'autoread' on, Neovim's default, it reloads
-- an unmodified buffer by itself; the callback then does not even run.) A buffer
-- with unsaved changes whose file changed is marked stale in the bars instead.
-- Gated by `browser.auto_reload`.

local api = vim.api
local uv = vim.uv or vim.loop

local M = {}

---@type uv.uv_timer_t|nil
local timer
---@type table|nil  # `lib.nvim.debounce` handle, there while the watching runs
local debounce
--- Watched directory -> its handle.
---@type table<string, uv.uv_fs_event_t>
local watchers = {}
--- Buffers to check after the next debounce.
---@type table<integer, boolean>
local dirty = {}
--- What the file of a buffer was on disk when Neovim last read or wrote it.
---@type table<integer, string>
local disk = {}
--- Buffers with unsaved changes whose file changed on disk.
---@type table<integer, boolean>
local stale = {}
---@type integer|nil
local augroup
--- True while a check of this module reloads: its FileChangedShellPost is ours.
local checking = false
local running = false

--- A burst of writes (a formatter, an editor saving in two steps) is one check.
M.DEBOUNCE_MS = 150
--- At most this many directories are watched; the rest are caught by the timer.
M.MAX_WATCHERS = 64

--- Whether `buf` is a plain file buffer.
---@param buf integer
---@return boolean
local function is_file(buf)
  if not api.nvim_buf_is_valid(buf) or not api.nvim_buf_is_loaded(buf) then
    return false
  end
  if vim.bo[buf].buftype ~= "" then
    return false
  end
  local name = api.nvim_buf_get_name(buf)
  return name ~= "" and not name:find("^%a[%w+.-]+://")
end

--- Whether `buf` is a file buffer this module may reload.
---@param buf integer
---@return boolean
local function reloadable(buf)
  return is_file(buf) and not vim.bo[buf].modified
end

--- The path of `buf` as the preview names its document.
---@param buf integer
---@return string|nil
local function doc_of(buf)
  return require("mdview.helper.normalize").path(api.nvim_buf_get_name(buf))
end

--- The buffers shown in the windows of the current tab.
---@return table<integer, boolean>
local function shown()
  local out = {}
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    out[api.nvim_win_get_buf(win)] = true
  end
  return out
end

--- The loaded file buffers that matter to the preview: what the windows of the
--- current tab show, what the preview can show, and what a room shows.
---@return integer[]
function M.candidates()
  local live_push = require("mdview.bindings.autocmds.live_push")
  local previewable = require("mdview.helper.previewable")
  local in_room = {}
  for _, room in ipairs(live_push.rooms()) do
    local doc = live_push.shown_document(room)
    if doc then
      in_room[doc] = true
    end
  end
  local visible = shown()
  local out = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if is_file(buf) and (visible[buf] or previewable.is(buf) or in_room[doc_of(buf)]) then
      out[#out + 1] = buf
    end
  end
  return out
end

--- What the file of `buf` is now: nil when it cannot be read.
---@param buf integer
---@return string|nil
local function disk_state(buf)
  local st = uv.fs_stat(api.nvim_buf_get_name(buf))
  return st and ("%d.%d:%d"):format(st.mtime.sec, st.mtime.nsec, st.size) or nil
end

--- Whether `buf` has unsaved changes and its file changed on disk meanwhile.
---@param buf integer
---@return boolean
function M.is_stale(buf)
  return stale[buf] == true and api.nvim_buf_is_valid(buf) and vim.bo[buf].modified
end

---@param buf integer
---@param value boolean
---@return nil
local function set_stale(buf, value)
  if (stale[buf] == true) == value then
    return
  end
  stale[buf] = value or nil
  require("mdview.core.tab_bar").schedule()
end

--- Remember what `buf` was read from or written to; it is not stale any more.
---@param buf integer
---@return nil
local function remember(buf)
  if is_file(buf) then
    disk[buf] = disk_state(buf)
    set_stale(buf, false)
  end
end

--- Mark `buf` stale (or not) by its file, without touching it.
---@param buf integer
---@return nil
local function look_stale(buf)
  if not vim.bo[buf].modified then
    set_stale(buf, false)
    return
  end
  local now = disk_state(buf)
  if now and disk[buf] and now ~= disk[buf] then
    set_stale(buf, true)
  end
end

--- Whether a buffer may be reloaded in the mode Neovim is in: not under the
--- cursor of an insert or a selection, nothing at all in a command line, a
--- pending operator or a prompt.
---@param buf integer
---@return boolean
local function mode_allows(buf)
  local mode = api.nvim_get_mode()
  if mode.blocking or vim.fn.getcmdwintype() ~= "" then
    return false
  end
  local m = mode.mode
  if m == "n" or m == "nt" or m == "ntT" then
    return true
  end
  if m:find("^[iRtvVsS\22\19]") then
    return buf ~= api.nvim_get_current_buf()
  end
  return false
end

--- Push the document of a reloaded buffer: into every room that shows it, and,
--- when it is in front, along the normal way (a tab that shows nothing yet).
---@param buf integer
---@return nil
local function push(buf)
  require("mdview.adapter.ws_client").wait_ready(function(ok)
    if not ok or not api.nvim_buf_is_valid(buf) then
      return
    end
    local live_push = require("mdview.bindings.autocmds.live_push")
    if live_push.refresh_shown(buf) == 0 and buf == api.nvim_get_current_buf() then
      live_push.push_buffer_changes(buf, { full = true, reason = "refresh" })
    end
  end)
end

--- Reload `buf` if its file changed on disk and it has no unsaved changes.
---@param buf integer
---@return boolean reloaded
function M.check(buf)
  if not reloadable(buf) then
    return false
  end
  local tick = api.nvim_buf_get_changedtick(buf)
  checking = true
  local id = api.nvim_create_autocmd("FileChangedShell", {
    buffer = buf,
    once = true,
    callback = function()
      local reason = vim.v.fcs_reason
      if (reason == "changed" or reason == "time") and not vim.bo[buf].modified then
        vim.v.fcs_choice = "reload"
      else
        -- Not ours to decide: Neovim warns about it once it is focused.
        vim.v.fcs_choice = ""
      end
    end,
  })
  pcall(vim.cmd.checktime, buf)
  pcall(api.nvim_del_autocmd, id)
  checking = false
  -- With 'autoread' (Neovim's default) the reload happens without the autocmd
  -- firing, so what counts is whether the buffer's text was replaced.
  return api.nvim_buf_is_valid(buf) and api.nvim_buf_get_changedtick(buf) ~= tick
end

--- Check `buf`: reload it if it may be, push it if it was, mark it stale if it
--- has unsaved changes and its file changed.
---@param buf integer
---@return boolean done # false: not in this mode, try again later
function M.visit(buf)
  if not is_file(buf) then
    return true
  end
  if vim.bo[buf].modified then
    look_stale(buf)
    return true
  end
  if not mode_allows(buf) then
    return false
  end
  if M.check(buf) then
    remember(buf)
    push(buf)
  end
  return true
end

--- Check the buffers in `bufs` (all candidates without), and keep the ones the
--- mode did not allow for later.
---@param bufs integer[]|nil
---@return nil
function M.run(bufs)
  for _, buf in ipairs(bufs or M.candidates()) do
    if M.visit(buf) then
      dirty[buf] = nil
    else
      dirty[buf] = true
    end
  end
end

--- One round over everything that matters (the safety net of the watchers).
---@return nil
function M.tick()
  M.run()
end

--- Check what waits, if anything does.
---@return nil
local function run_dirty()
  local bufs = {}
  for buf in pairs(dirty) do
    if api.nvim_buf_is_valid(buf) then
      bufs[#bufs + 1] = buf
    else
      dirty[buf] = nil
    end
  end
  if #bufs > 0 then
    M.run(bufs)
  end
end

---@return nil
local function arm_debounce()
  if debounce then
    debounce.call()
  end
end

--- A file in `dir` was touched: queue the buffers it can be.
---@param dir string
---@param filename string|nil
---@return nil
local function changed_in(dir, filename)
  local wanted = filename and vim.fs.basename(filename):lower() or nil
  -- By name first: a busy directory sends many events for files nobody has open.
  local hit = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    local name = api.nvim_buf_get_name(buf)
    if (not wanted or vim.fs.basename(name):lower() == wanted) and vim.fs.dirname(name) == dir then
      hit[buf] = true
    end
  end
  if not next(hit) then
    return
  end
  for _, buf in ipairs(M.candidates()) do
    if hit[buf] then
      dirty[buf] = true
      arm_debounce()
    end
  end
end

---@param dir string
---@return nil
local function unwatch(dir)
  local handle = watchers[dir]
  watchers[dir] = nil
  if handle then
    pcall(handle.stop, handle)
    pcall(handle.close, handle)
  end
end

--- Whether an event says that the watch itself is over: an error, or (Windows) the watched folder was deleted, which
--- libuv reports with the path of the folder, as it was given, instead of a name in it. libuv listens on after either,
--- and the dead handle answers at once: without an end that is an endless stream of events, and Neovim hangs.
--- Only that very path counts: below a short 8.3 path a plain change can come as `\0\file.md`.
---@param err string|nil
---@param filename string|nil
---@param dir string  as it is watched
---@return boolean
local function watch_is_over(err, filename, dir)
  return err ~= nil or filename == dir
end

--- Watch exactly the directories of the candidates (at most `MAX_WATCHERS`).
---@return nil
function M.rewatch()
  if not running then
    return
  end
  local want, count = {}, 0
  for _, buf in ipairs(M.candidates()) do
    local dir = vim.fs.dirname(api.nvim_buf_get_name(buf))
    if not want[dir] and count < M.MAX_WATCHERS then
      want[dir] = true
      count = count + 1
    end
    if disk[buf] == nil and not vim.bo[buf].modified then
      disk[buf] = disk_state(buf)
    end
  end
  for dir in pairs(watchers) do
    if not want[dir] then
      unwatch(dir)
    end
  end
  for dir in pairs(want) do
    if not watchers[dir] then
      local handle = uv.new_fs_event()
      local ok = handle
        and handle:start(dir, {}, function(err, filename)
          if watch_is_over(err, filename, dir) then
            -- At once, not scheduled: see above. The timer watches the folder again when it is back.
            if watchers[dir] == handle then
              unwatch(dir)
            end
            return
          end
          vim.schedule(function()
            if running then
              changed_in(dir, filename)
            end
          end)
        end)
      if handle and ok == 0 then
        watchers[dir] = handle
      elseif handle then
        pcall(handle.close, handle)
      end
    end
  end
end

--- The directories watched now.
---@return string[]
function M.watched()
  local list = vim.tbl_keys(watchers)
  table.sort(list)
  return list
end

local rewatch_queued = false
---@return nil
local function queue_rewatch()
  if rewatch_queued then
    return
  end
  rewatch_queued = true
  vim.schedule(function()
    rewatch_queued = false
    M.rewatch()
  end)
end

--- Stop the watchers and the timers.
---@return nil
function M.stop()
  running = false
  if augroup then
    require("lib.nvim.bindings.autocmd").group("MdviewAutoReload", true)
    pcall(api.nvim_del_augroup_by_id, augroup)
    augroup = nil
  end
  for dir in pairs(watchers) do
    unwatch(dir)
  end
  if timer then
    pcall(timer.stop, timer)
    pcall(timer.close, timer)
  end
  if debounce then
    debounce.cancel()
  end
  timer, debounce = nil, nil
  dirty, disk, stale = {}, {}, {}
end

--- Start watching (once per session; `browser.auto_reload = false` leaves it out).
---@return nil
function M.attach()
  M.stop()
  local cfg = require("mdview.config.browser").defaults
  if cfg.auto_reload == false then
    return
  end
  running = true
  local ms = tonumber(cfg.auto_reload_ms) or 5000
  ms = math.max(200, math.floor(ms))
  timer = uv.new_timer()
  if not timer then
    return
  end
  -- A timer must not keep Neovim from exiting.
  timer:unref()
  debounce = require("lib.nvim.debounce").new(run_dirty, M.DEBOUNCE_MS)
  timer:start(
    ms,
    ms,
    vim.schedule_wrap(function()
      M.rewatch()
      M.tick()
    end)
  )

  local autocmd = require("lib.nvim.bindings.autocmd")
  -- A group of its own: gone with `stop()`, whoever started the watching.
  augroup = autocmd.group("MdviewAutoReload", true)
  local function on(events, desc, callback, pattern)
    autocmd.create(events, callback, { group = augroup, desc = desc, pattern = pattern })
  end
  on({ "BufReadPost", "BufWritePost" }, "[mdview] Remember what a buffer was read from", function(ev)
    remember(ev.buf)
    queue_rewatch()
  end)
  on({ "BufNewFile", "BufFilePost", "BufDelete", "BufWipeout", "BufUnload" }, "[mdview] Keep the watchers", function()
    queue_rewatch()
  end)
  on("FileChangedShellPost", "[mdview] Push a buffer Neovim reloaded to the preview", function(ev)
    if checking then
      return
    end
    -- Also fired for a buffer Neovim only warned about: that one stays stale.
    if vim.bo[ev.buf].modified then
      look_stale(ev.buf)
      return
    end
    remember(ev.buf)
    push(ev.buf)
  end)
  -- Back in Normal mode: what had to wait.
  on("ModeChanged", "[mdview] Reload what had to wait for Normal mode", function()
    if next(dirty) then
      arm_debounce()
    end
  end, "*:n*")

  M.rewatch()
  M.tick()
end

--- Bring Neovim's buffers and every open preview up to date (the Sync button of
--- the group bar, `:MDView refresh`).
---@return { docs: integer, reloaded: integer, stale: string[] }
function M.sync_all()
  local live_push = require("mdview.bindings.autocmds.live_push")
  local result = { docs = 0, reloaded = 0, stale = {} }
  local rooms = live_push.rooms()
  local by_doc = {}
  for _, buf in ipairs(M.candidates()) do
    local tick = api.nvim_buf_get_changedtick(buf)
    if vim.bo[buf].modified then
      look_stale(buf)
      if M.is_stale(buf) then
        result.stale[#result.stale + 1] = vim.fs.basename(api.nvim_buf_get_name(buf))
      end
    elseif mode_allows(buf) and M.check(buf) then
      result.reloaded = result.reloaded + 1
    end
    if api.nvim_buf_get_changedtick(buf) ~= tick then
      remember(buf)
    end
    local doc = doc_of(buf)
    if doc then
      by_doc[doc] = buf
    end
  end
  for _, room in ipairs(rooms) do
    local buf = by_doc[live_push.shown_document(room)]
    if buf then
      result.docs = result.docs + 1
    end
  end
  require("mdview.adapter.ws_client").wait_ready(function(ok)
    if not ok then
      return
    end
    for _, buf in pairs(by_doc) do
      if api.nvim_buf_is_valid(buf) then
        live_push.refresh_shown(buf)
      end
    end
    -- A page that still shows a document nobody has open any more.
    require("mdview.core.closed_document").sweep(true)
  end)
  require("mdview.core.tab_bar").schedule()
  return result
end

--- One line for the person about a `sync_all()`.
---@param result { docs: integer, reloaded: integer, stale: string[] }
---@return string
function M.describe(result)
  local line = ("Synced %d document(s), %d reloaded from disk"):format(result.docs, result.reloaded)
  if #result.stale > 0 then
    line = line .. ("; unsaved changes in Neovim, not reloaded: %s"):format(table.concat(result.stale, ", "))
  end
  return line
end

return M
