---@module 'mdview.core.tab_bar'
-- The bar of Neovim tabs at the top of the preview (browser.tab_bar,
-- `:MDView tabbar`).
--
-- Neovim sends the list of its tabpages as a control message
-- (`{"tabs": [...]}`, or `{"tabs": false}` to remove the bar) whenever a tab is
-- opened, closed or entered, or the window in front shows another buffer. A
-- click in the bar comes back over the existing /nav queue as
-- "mdview-tab:<handle>", and a tab that was just (re)loaded asks for the list
-- with "mdview-tab:refresh": the relay keeps no controls for later, and it
-- needs nothing new for either.
--
-- Switching only moves Neovim to that tabpage; the preview then follows the
-- document in front through the usual BufEnter push.

local api = vim.api

local notify = require("lib.nvim.notify").create("").notify

local M = {}

M.PREFIX = "mdview-tab:"
M.REFRESH = "refresh"
--- At most this many tabs go into one message.
M.MAX_TABS = 100
--- Changes within this window are sent once (`:tabonly` closes many at a time).
M.DEBOUNCE_MS = 30
--- What can change the list or a label.
M.EVENTS = { "TabNew", "TabClosed", "TabEnter", "WinEnter", "BufWinEnter", "BufFilePost", "WinClosed" }

---@class mdview.TabEntry
---@field id integer tabpage handle, stable while the tab lives
---@field nr integer tab number as `:tabnext` counts it
---@field name string file name (tail) of the buffer in the tab's current window
---@field md boolean that buffer is something the preview shows
---@field current boolean the current tabpage

---@return boolean
function M.enabled()
  return require("mdview.config.browser").defaults.tab_bar == true
end

---@param buf integer
---@return string
local function label(buf)
  local name = api.nvim_buf_get_name(buf)
  if name == "" then
    return "[No Name]"
  end
  local tail = vim.fn.fnamemodify(name, ":t")
  return tail ~= "" and tail or name
end

--- The tabpages of this Neovim, in order.
---@return mdview.TabEntry[]
function M.list()
  local previewable = require("mdview.helper.previewable")
  local current = api.nvim_get_current_tabpage()
  local out = {}
  for nr, tab in ipairs(api.nvim_list_tabpages()) do
    if nr > M.MAX_TABS then
      break
    end
    local buf = api.nvim_win_get_buf(api.nvim_tabpage_get_win(tab))
    local ok, md = pcall(previewable.is, buf)
    out[#out + 1] = {
      id = tab,
      nr = nr,
      name = label(buf),
      md = ok and md == true,
      current = tab == current,
    }
  end
  return out
end

--- Send the list now (or, with the bar off, nothing).
---@param room string|nil # the room to send to; nil: every open preview
---@return boolean sent
function M.push(room)
  if not M.enabled() or not require("mdview.core.state").get_server() then
    return false
  end
  local control = require("mdview.adapter.control")
  local fields = { tabs = M.list() }
  if room then
    return control.send(fields, room)
  end
  return control.broadcast(fields)
end

--- Remove the bar from the open previews.
---@return boolean sent
function M.clear()
  if not require("mdview.core.state").get_server() then
    return false
  end
  return require("mdview.adapter.control").broadcast({ tabs = false })
end

local generation = 0

--- Send the list after the current burst of changes.
---@return nil
function M.schedule()
  if not M.enabled() then
    return
  end
  generation = generation + 1
  local mine = generation
  vim.defer_fn(function()
    if mine == generation then
      M.push()
    end
  end, M.DEBOUNCE_MS)
end

--- Is `href` (from /nav) a message of the bar?
---@param href any
---@return boolean
function M.is_request(href)
  return type(href) == "string" and href:sub(1, #M.PREFIX) == M.PREFIX
end

--- Act on a message of the bar from the preview watching `room`.
---@param room string
---@param href string
---@return nil
function M.handle(room, href)
  if not M.enabled() then
    return
  end
  local arg = href:sub(#M.PREFIX + 1)
  if arg == M.REFRESH then
    M.push(room)
    return
  end
  -- A handle is a plain positive integer; anything else ("1e400", "0x10",
  -- "1.5") is not one of ours.
  local handle = arg:match("^%d+$") and #arg <= 9 and tonumber(arg) or nil
  if not handle or not api.nvim_tabpage_is_valid(handle) then
    -- Closed since the list was sent: show the tabs as they are now.
    M.push(room)
    return
  end
  if handle == api.nvim_get_current_tabpage() then
    return
  end
  local mode = api.nvim_get_mode()
  if mode.blocking or mode.mode:sub(1, 1) ~= "n" then
    -- Typing, a command line, a pending operator: a tab switch from outside
    -- would cut into it. The bar is set back to the tab Neovim is in.
    pcall(require("mdview.adapter.control").send, {
      notice = "Neovim is busy (" .. mode.mode .. "): switch tabs once it is back in Normal mode",
    }, room)
    M.push(room)
    return
  end
  local ok, err = pcall(api.nvim_set_current_tabpage, handle)
  if not ok then
    notify("[mdview] tab bar: " .. tostring(err), vim.log.levels.WARN)
    M.push(room)
  end
end

--- Keep the bar current during the session; each event is gated on
--- browser.tab_bar, so `:MDView tabbar on` takes effect on a running session.
---@param group integer
---@return nil
function M.attach(group)
  local autocmd = require("lib.nvim.bindings.autocmd")
  -- Not BufEnter: the session's BufEnter features share one autocmd (the
  -- enter hub), and that one fires only for previewable buffers. Entering
  -- another window, or showing another buffer in one, is what changes a label.
  autocmd.create(M.EVENTS, function()
    M.schedule()
  end, {
    desc = "[mdview] Keep the tab bar of the browser preview in step with the Neovim tabs",
    group = group,
  })
end

return M
