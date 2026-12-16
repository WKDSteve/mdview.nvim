---@module 'mdview.bindings.autocmds.auto_reload'
-- Reload a buffer that was changed on disk behind Neovim's back (Claude or a
-- formatter writing the file, `git checkout`) while Neovim is not in front.
--
-- Neovim only looks for such a change on `:checktime`, which it runs when it
-- gets the focus or when a buffer is entered. The buffer in front therefore
-- stayed stale, and so did the preview, until Neovim was focused once. While a
-- session runs, a timer does that check for the buffers shown in the windows of
-- the current tab, every `browser.auto_reload_ms`.
--
-- Only a buffer without unsaved changes is reloaded: with `FileChangedShell` in
-- place the callback answers "reload" for a changed file and leaves everything
-- else (deleted, mode only, a buffer with unsaved changes) to Neovim's own
-- warning on the next focus. (With 'autoread' on, Neovim's default, it reloads
-- an unmodified buffer by itself; the callback then does not even run.) A reloaded buffer
-- in front is pushed to the preview at once. Gated by `browser.auto_reload`.

local api = vim.api
local uv = vim.uv or vim.loop

local M = {}

---@type uv.uv_timer_t|nil
local timer

--- Whether `buf` is a plain file buffer this module may reload.
---@param buf integer
---@return boolean
local function reloadable(buf)
  if not api.nvim_buf_is_valid(buf) or not api.nvim_buf_is_loaded(buf) then
    return false
  end
  local bo = vim.bo[buf]
  if bo.buftype ~= "" or bo.modified then
    return false
  end
  return api.nvim_buf_get_name(buf) ~= ""
end

--- Reload `buf` if its file changed on disk and it has no unsaved changes.
---@param buf integer
---@return boolean reloaded
function M.check(buf)
  if not reloadable(buf) then
    return false
  end
  local tick = api.nvim_buf_get_changedtick(buf)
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
  -- With 'autoread' (Neovim's default) the reload happens without the autocmd
  -- firing, so what counts is whether the buffer's text was replaced.
  return api.nvim_buf_is_valid(buf) and api.nvim_buf_get_changedtick(buf) ~= tick
end

--- The buffers shown in the windows of the current tab, the current one first.
---@return integer[]
local function shown()
  local current = api.nvim_get_current_buf()
  local out, seen = { current }, { [current] = true }
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    local buf = api.nvim_win_get_buf(win)
    if not seen[buf] then
      seen[buf] = true
      out[#out + 1] = buf
    end
  end
  return out
end

--- One round: check what is shown, and tell the preview about a reloaded buffer in front.
---@return nil
function M.tick()
  -- Not while Neovim is busy with something else: a reload under the cursor of
  -- an insert, a command line or a pending operator would be a surprise.
  local mode = api.nvim_get_mode()
  if mode.blocking or mode.mode:sub(1, 1) ~= "n" or vim.fn.getcmdwintype() ~= "" then
    return
  end
  local current = api.nvim_get_current_buf()
  for _, buf in ipairs(shown()) do
    if M.check(buf) and buf == current then
      require("mdview.adapter.ws_client").wait_ready(function(ok)
        if ok and api.nvim_buf_is_valid(buf) then
          require("mdview.bindings.autocmds.live_push").push_buffer_changes(buf, { full = true, reason = "refresh" })
        end
      end)
    end
  end
end

--- Stop the timer.
---@return nil
function M.stop()
  if timer then
    pcall(timer.stop, timer)
    pcall(timer.close, timer)
    timer = nil
  end
end

--- Start the timer (once per session; `browser.auto_reload = false` leaves it out).
---@return nil
function M.attach()
  M.stop()
  local cfg = require("mdview.config.browser").defaults
  if cfg.auto_reload == false then
    return
  end
  local ms = tonumber(cfg.auto_reload_ms) or 1000
  ms = math.max(200, math.floor(ms))
  timer = uv.new_timer()
  if not timer then
    return
  end
  -- A timer must not keep Neovim from exiting.
  timer:unref()
  timer:start(ms, ms, vim.schedule_wrap(M.tick))
end

return M
