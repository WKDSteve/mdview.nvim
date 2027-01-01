---@module 'mdview.core.busy'
-- "Neovim is busy": a request from the preview (open a file, switch or close a
-- buffer, a new buffer) is refused while Neovim is not in Normal mode, because
-- it would cut into what you are doing there. Instead of only saying so, the
-- message offers a button, "Escape to Normal mode"; one click leaves the mode
-- and then does what was asked, so there is no second pick.
--
-- The request is remembered per room for TIMEOUT_MS; a click after that, or
-- with nothing remembered, does nothing but say so. The button is offered only
-- where leaving the mode loses nothing that is not on screen: not in a command
-- line (what is typed there would be dropped), not in a terminal job.

local api = vim.api
local uv = vim.uv or vim.loop

local M = {}

--- How long a refused request can still be carried out by the button.
M.TIMEOUT_MS = 30000

--- The id the button sends back (`mdview-tab:act:<id>`).
M.ACTION = "normal"

--- The mode Neovim is in when a switch from outside would cut into it (typing,
--- a command line, a pending operator); nil in Normal mode.
---@return string|nil mode
function M.mode()
  local mode = api.nvim_get_mode()
  if mode.blocking or mode.mode:sub(1, 1) ~= "n" then
    return mode.mode
  end
  return nil
end

---@type table<string, { retry: fun(), at: integer }>
local pending = {}

--- Can <Esc> leave `mode` without losing anything? Visual and select mode,
--- a pending operator, insert and replace mode: yes; a command line: no.
---@param mode string `nvim_get_mode().mode`
---@return boolean
function M.escapable(mode)
  if mode:sub(1, 2) == "no" then
    return true
  end
  local first = mode:sub(1, 1)
  return first == "v"
    or first == "V"
    or first == "\22"
    or first == "s"
    or first == "S"
    or first == "\19"
    or first == "i"
    or first == "R"
end

---@param room string
---@param fields table
local function send(room, fields)
  pcall(require("mdview.adapter.control").send, fields, room)
end

--- Say that Neovim is busy in `mode`, and offer the button when `mode` allows
--- it. `retry` runs the refused request again once Neovim is in Normal mode.
---@param room string
---@param mode string
---@param text string e.g. "open it once Neovim is back in Normal mode"
---@param retry fun()
---@return nil
function M.notice(room, mode, text, retry)
  local fields = { notice = "Neovim is busy (" .. mode .. "): " .. text, noticeKind = "warn" }
  if M.escapable(mode) then
    pending[room] = { retry = retry, at = uv.now() }
    fields.noticeAction = { id = M.ACTION, label = "Escape to Normal mode" }
  else
    pending[room] = nil
  end
  send(room, fields)
end

--- The click on the button: leave the mode and carry out the request.
---@param room string
---@return nil
function M.act(room)
  local request = pending[room]
  pending[room] = nil
  if not request or uv.now() - request.at > M.TIMEOUT_MS then
    send(room, { notice = "That request has expired: ask again", noticeKind = "warn" })
    return
  end
  -- "x": run the key now, so the mode is Normal when it is looked at again.
  pcall(api.nvim_feedkeys, api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
  local mode = api.nvim_get_mode()
  if mode.blocking or mode.mode:sub(1, 1) ~= "n" or mode.mode:sub(1, 2) == "no" then
    send(room, { notice = "Neovim is still busy (" .. mode.mode .. "): leave it by hand", noticeKind = "warn" })
    return
  end
  request.retry()
end

--- Forget what is remembered (for tests, and when a session ends).
---@return nil
function M._reset()
  pending = {}
end

return M
