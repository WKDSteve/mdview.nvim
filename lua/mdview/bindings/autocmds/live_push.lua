---@module 'mdview.bindings.autocmds.live_push'
-- Setup live markdown push on insert/change events and on save.
-- Always sends the full current buffer content via mdview.adapter.ws_client;
-- the client WASM renderer needs whole-document context to render correctly,
-- so partial-line diff pushing is not compatible with the current
-- architecture (line-diff transport may be reintroduced later as a
-- bandwidth optimization once the client can reconstruct full text from
-- diffs).
-- Adds debug logging controlled via mdview.config.defaults.debug_preview

local api = vim.api
local ws_client = require("mdview.adapter.ws_client")
local session = require("mdview.core.session")
local previewable = require("mdview.helper.previewable")
local pin = require("mdview.core.pin")
local log = require("mdview.helper.log")
local normalize = require("mdview.helper.normalize")
local target_key = require("mdview.helper.target_key")
local defaults = require("mdview.config").defaults
local autocmd = require("lib.nvim.bindings.autocmd")

local M = {}

-- Last document previewed per target room, so a doc-changed ping fires once per
-- new document (not per keystroke). Reset each attach cycle.
---@type table<string, string>
M._last_doc = {}

--- The document Neovim last put into `room`: what the tab of that room shows.
--- `nil` for a room it never pushed a document into.
---@param room string
---@return string|nil
function M.shown_document(room)
  return M._last_doc[room]
end

--- Whether the tab of `room` holds another document than `bufnr`, which is in
--- front: `:MDView start other.md` shows a file no window has. Its lines and
--- columns are not those of `bufnr`, so a position in `bufnr` is no news for it.
--- A buffer switch whose text is still on its way does not count.
---@param bufnr integer
---@param room string|nil
---@return boolean
function M.shows_other(bufnr, room)
  local shown = room and M.shown_document(room)
  local path = shown and normalize.path(api.nvim_buf_get_name(bufnr))
  return path ~= nil and shown ~= path and require("mdview.bindings.autocmds.buffer_switch")._last ~= path
end

--- Every room Neovim pushed a document into this session, sorted: the rooms
--- open preview tabs watch (one per document with `browser.behavior =
--- "new_tab"`/`"manual"`).
---@return string[]
function M.rooms()
  local list = vim.tbl_keys(M._last_doc)
  table.sort(list)
  return list
end

--- Forget what Neovim put into `room` (a generated view that ended, see
--- core/generated): the room shows no document of this session any more.
---@param room string
---@return nil
function M.forget_room(room)
  M._last_doc[room] = nil
  require("mdview.core.file_picker").refresh_places(room)
end

--- Record (and announce to the tab) that `path` is the document now shown in
--- `room`. Called for every push of a document into a room: the content push of
--- an edit or a save, and the content push of a buffer switch. A no-op when it
--- already is that document.
---@param room string
---@param path string # normalized document path
---@return nil
function M.announce_document(room, path)
  require("mdview.core.closed_document").reopened(room)
  if M._last_doc[room] ~= path then
    M._last_doc[room] = path
    ws_client.send_doc(room, path)
    require("mdview.core.file_picker").refresh_places(room)
  end
end

--- Push the document of `bufnr` again into every room that shows it: after a
--- reload from disk, or on request. Unlike `push_buffer_changes` without a
--- room, this never moves a tab to another document.
---@param bufnr integer
---@return integer rooms # how many rooms show it
function M.refresh_shown(bufnr)
  if not api.nvim_buf_is_valid(bufnr) then
    return 0
  end
  local path = normalize.path(api.nvim_buf_get_name(bufnr))
  if not path or path == "" then
    return 0
  end
  local n = 0
  for _, room in ipairs(M.rooms()) do
    if M.shown_document(room) == path then
      n = n + 1
      M.push_buffer_changes(bufnr, { room = room, side = true, full = true, reason = "refresh" })
    end
  end
  if n > 0 then
    -- A push into a given room is no news for the tabs of other languages.
    require("mdview.core.lang_rooms").push(bufnr, { path = path, reason = "refresh", full = true })
  end
  return n
end

-- Throttle for TextChanged/TextChangedI. Unthrottled, every keystroke
-- spawned its own curl process, which is what the throttle exists to stop. Unlike scroll_sync's throttle — which just drops a ping
-- that arrives too soon, fine for a transient scroll position — dropping a
-- content push would leave the preview stale indefinitely with nothing else to
-- trigger a resync. So `lib.nvim.patterns.throttle` runs the first push at once
-- and defers the rest of the window to a single trailing push with the latest
-- buffer, guaranteeing the latest content is eventually sent no more than
-- `live_push_throttle_ms` after it was made. One throttle per buffer: it keeps
-- only the latest call, so with a shared one an edit in another buffer inside
-- the window replaced the waiting push, and the tab of the first buffer never
-- got its last edit. The throttle's window is fixed at creation, so all of them
-- are rebuilt when the configured value changes (the option used to be read on
-- every keystroke).
---@type table<integer, Lib.Patterns.Throttle.Handle>
local push_throttles = {}
---@type integer|nil
local push_throttle_ms = nil

--- Push an edit or a save of `bufnr`, without taking a tab away from the document
--- in front. `:wa`, an autosave and an edit that waited for the throttle all reach
--- buffers the person is not in (any more): with `browser.behavior = "reuse"` the
--- one tab would jump to them. Such a buffer only updates the tabs that show it.
---@param bufnr integer
---@param opts { full?: boolean, reason?: string }|nil
---@return nil
local function push_in_place(bufnr, opts)
  if not api.nvim_buf_is_valid(bufnr) then
    return
  end
  local path = normalize.path(api.nvim_buf_get_name(bufnr))
  local shown = path and M.shown_document(target_key.resolve(bufnr) or path)
  if not shown or shown == path then
    M.push_buffer_changes(bufnr, opts)
    return
  end
  -- During the autocmd of a `:wa` the written buffer is the current one, so who
  -- is in front is only known once it is over.
  vim.schedule(function()
    if not api.nvim_buf_is_valid(bufnr) then
      return
    end
    if bufnr == api.nvim_get_current_buf() then
      M.push_buffer_changes(bufnr, opts)
    else
      M.refresh_shown(bufnr)
    end
  end)
end

---@internal
---@return nil
local function cancel_pending()
  for _, throttle in pairs(push_throttles) do
    throttle.cancel()
  end
  push_throttles = {}
end
M._cancel_pending = cancel_pending -- exposed for teardown (bindings/autocmds/init.lua) and tests

-- Send the current content of bufnr to the relay for `bufnr`'s room and store a
-- session snapshot for bookkeeping. Routing (per-path vs the preview key) and
-- full-vs-diff (when experimental.line_diff is on) are decided here / in
-- ws_client.send_content. Pass { full = true } to force a full snapshot (e.g.
-- on save or when seeding a freshly opened tab).
---@param bufnr integer
---@param opts { full?: boolean, reason?: string, room?: string, explicit?: boolean, side?: boolean }|nil # side: `room` is a tab of its own (core/side_tabs), which a pin does not hold back; explicit: an `open` of a generated view asked for this push, so the background guard does not hold it back; room: push to this room instead of the current one; reason: "edit"|"save"|"switch"|"enable"|"refresh" (for the display transform)
function M.push_buffer_changes(bufnr, opts)
  if not previewable.is(bufnr) then
    log.debug("skipping buffer, not previewable", nil, "livepush", true)
    return
  end

  local path = api.nvim_buf_get_name(bufnr)
  if path == "" then
    log.debug("skipping buffer, empty path", nil, "livepush", true)
    return
  end

  local norm_path = normalize.path(path)
  if norm_path then
    path = norm_path
  else
    log.debug("normalized path ist nil", vim.log.levels.ERROR, "live_push", true)
    return
  end

  -- In "reuse" browser_behavior the single preview tab follows the active
  -- buffer, so route this buffer's content to the room the open tab is
  -- watching (the preview key) rather than this buffer's own path. For
  -- "new_tab"/"manual" — and whenever no tab has been opened yet — push to
  -- the buffer's own path, i.e. the original per-document room model.
  -- `opts.room`: bring a tab of another room up to date (a write-back request of
  -- an older tab, see inbound_poll), instead of the room Neovim feeds now.
  local target = opts and opts.room or target_key.resolve(bufnr) or path

  -- Tabs of their own for this document get it too, whatever the main tab does.
  if not (opts and opts.room) then
    require("mdview.core.side_tabs").prune()
    for _, room in ipairs(require("mdview.core.side_tabs").rooms_for(path)) do
      if room ~= target then
        M.push_buffer_changes(
          bufnr,
          { room = room, side = true, full = opts and opts.full, reason = opts and opts.reason }
        )
      end
    end
  end

  -- The preview is pinned to a different document (:MDView pin): this
  -- buffer's content would land in the pinned tab's room and replace what it
  -- is holding, which is the one thing a pin exists to prevent.
  local side = opts and opts.side == true or require("mdview.core.side_tabs").is_side(target)
  if not side and pin.blocks(bufnr) then
    log.debug("skipping buffer, preview pinned to " .. tostring(pin.get()), nil, "livepush", true)
    return
  end

  -- A generated view in the background (its owner refreshed it while the person
  -- works elsewhere) must not take the tab of "reuse" away from the document it
  -- shows now.
  local generated = require("mdview.core.generated")
  if generated.is(bufnr) and not (opts and opts.explicit) and not generated.may_push(bufnr, target) then
    log.debug("skipping generated view in the background, room shows another document", nil, "livepush", true)
    return
  end

  local first = true
  local full = opts and opts.full == true or nil
  -- The tabs of other display languages follow the room the preview follows (see core/lang_rooms): a push into
  -- another room (a write-back of an older tab) is no news for them.
  if not (opts and opts.room) then
    require("mdview.core.lang_rooms").push(bufnr, {
      path = path,
      reason = opts and opts.reason or (full and "save" or "edit"),
      full = full,
    })
  end
  -- Without a display transform this runs once, synchronously, with the buffer
  -- text. With one (a display language, browser.transform) it may run several
  -- times: a first valid text, patches, the finished document -- each of them
  -- with as many lines as the buffer. `original` is the buffer text itself.
  require("mdview.core.mirror").lines_async(bufnr, function(lines, final, original)
    -- The answer of a transform comes later (even the first text: language.nvim
    -- never calls back before it has returned) and can land after the buffer is
    -- gone or the preview was pinned to another document meanwhile. A push that
    -- waited for the throttle too: `:bdelete` keeps the number, without a text.
    if not api.nvim_buf_is_loaded(bufnr) or (not side and pin.blocks(bufnr)) then
      return
    end
    ws_client.send_content(target, lines, { full = full })

    -- The buffer's own fenced-code highlighting, for browser.highlighter =
    -- "nvim". A no-op under any other highlighter, and sent after the content on
    -- purpose: the client paints spans onto a rendered document. Fences are
    -- never touched by a transform, and no line moves, so the spans still fit.
    require("mdview.core.fence_spans").push(bufnr, target)

    if first then
      first = false
      -- The bookkeeping snapshot is always the buffer text, never the transform.
      session.store(path, original)
      -- Tell the tab which document it's now showing whenever it changes
      -- (initial push, or a buffer switch in "reuse" mode) — powers browser
      -- Back/Forward. Keyed by target room so it fires once per new document,
      -- not per keystroke.
      M.announce_document(target, path)
    end
    if final then
      log.debug("content push sent (target=" .. target .. ") and session stored for " .. path, nil, "livepush", true)
    end
  end, { target = target, path = path, reason = opts and opts.reason or (full and "save" or "edit") })
end

--- Setup autocmds for live push and save. Called once per attach cycle from
--- mdview.bindings.autocmds.attach (whose own augroup_id guard prevents
--- double-attach); no separate dedup needed here.
--- @param group integer|nil # augroup id; nil registers without a group
--- (nvim_create_autocmd rejects group = 0, so nil must NOT be coerced to 0)
function M.attach(group)
  log.debug("setting up live push autocmds", nil, "livepush", true)
  M._last_doc = {} -- fresh session: re-announce the document on the first push
  require("mdview.core.side_tabs").reset()
  cancel_pending()

  ---@internal
  ---@param bufnr integer
  ---@return nil
  local function push_now(bufnr)
    ws_client.wait_ready(function(ok)
      if not ok then
        return
      end
      log.debug("TextChanged fired, buf: " .. bufnr, nil, "livepush", true)
      push_in_place(bufnr)
    end)
  end

  ---@internal
  ---@param bufnr integer
  ---@return Lib.Patterns.Throttle.Handle
  local function throttle_for(bufnr)
    local ms = defaults.live_push_throttle_ms or 150
    if ms ~= push_throttle_ms then
      -- What waits in the old window goes out now: the edit that finds the new
      -- value may be one of another buffer.
      local old = push_throttles
      push_throttles = {}
      push_throttle_ms = ms
      for _, throttle in pairs(old) do
        throttle.flush()
      end
    end
    local throttle = push_throttles[bufnr]
    if not throttle then
      throttle = require("lib.nvim.patterns.throttle").new(push_now, ms)
      push_throttles[bufnr] = throttle
    end
    return throttle
  end

  local function on_text_changed(args)
    throttle_for(args.buf).call(args.buf)
  end

  local opts_a = {
    pattern = defaults.ft_pattern,
    desc = "[mdview] Push buffer changes to the browser preview (throttled)",
  }
  if group then
    opts_a.group = group
  end
  autocmd.create({ "TextChanged", "TextChangedI" }, on_text_changed, opts_a)

  -- A buffer that is gone has nothing left to push: drop its throttle and the
  -- timer in it. Not on BufUnload, which `:edit` fires as well: there the waiting
  -- push still brings the reloaded text.
  local function on_gone(args)
    local throttle = push_throttles[args.buf]
    if throttle then
      push_throttles[args.buf] = nil
      throttle.cancel()
    end
  end
  local opts_gone = { desc = "[mdview] Drop the waiting preview push of a deleted buffer" }
  if group then
    opts_gone.group = group
  end
  autocmd.create({ "BufDelete", "BufWipeout" }, on_gone, opts_gone)

  local function on_write(args)
    -- The save after a write-back: the preview already shows this text, and a
    -- re-render could take a field the person is typing in away from them.
    if require("mdview.adapter.writeback_save").is_saving(args.buf) then
      return
    end
    ws_client.wait_ready(function(ok)
      if not ok then
        return
      end
      log.debug("BufWritePost fired, full push, buf: " .. args.buf, nil, "livepush", true)
      -- Force a full snapshot on save: cheap resync point that reseeds
      -- the relay's LastPayload and heals any diff desync.
      push_in_place(args.buf, { full = true, reason = "save" })
    end)
  end

  local opts_b = {
    pattern = require("mdview.helper.image_file").with_patterns(defaults.ft_pattern),
    desc = "[mdview] Push a full buffer snapshot to the browser preview on write",
  }
  if group then
    opts_b.group = group
  end
  autocmd.create("BufWritePost", on_write, opts_b)

  -- :file / :saveas gives the shown buffer another name. The room remembers the
  -- old path as the document on screen, which no buffer carries any more, so a
  -- write-back would find none. Pushing the (current) buffer announces the new
  -- path, as any push of a document does. Not from inside the event: `:terminal`
  -- (and many a plugin's scratch buffer) names its buffer first and sets
  -- 'buftype' after that, so only then it is known not to be a document.
  local function on_rename(args)
    if args.buf ~= api.nvim_get_current_buf() then
      return
    end
    ws_client.wait_ready(function(ok)
      if not ok then
        return
      end
      vim.schedule(function()
        if api.nvim_buf_is_valid(args.buf) and args.buf == api.nvim_get_current_buf() then
          M.push_buffer_changes(args.buf, { full = true, reason = "refresh" })
        end
      end)
    end)
  end
  local opts_c = {
    pattern = require("mdview.helper.image_file").with_patterns(defaults.ft_pattern),
    desc = "[mdview] Announce a renamed document to the browser preview",
  }
  if group then
    opts_c.group = group
  end
  autocmd.create("BufFilePost", on_rename, opts_c)
end

return M
