---@module 'mdview.core.tab_bar'
-- The bars of Neovim tabs and buffers at the top of the preview:
--   * the tab bar    (browser.tab_bar,    `:MDView tabbar`)    — the tabpages
--   * the buffer bar (browser.buffer_bar, `:MDView bufferbar`) — the listed buffers
--   * the group bar  (browser.group_bar,  `:MDView groupbar`)  — each tabpage
--     with the buffers that belong to it
--
-- Neovim sends the lists as one control message (`{"tabs": [...],
-- "buffers": [...], "groups": [...]}`, `false` for a bar that is off) whenever
-- a tab or buffer is opened, closed or entered, or a window shows another
-- buffer. A click in a bar comes back over the existing /nav queue:
--   "mdview-tab:<tab>"        switch to that tabpage
--   "mdview-tab:b<buf>"       show that buffer in the current window
--   "mdview-tab:<tab>/<buf>"  switch to that tabpage, then to that buffer there
-- and a tab that was just (re)loaded asks for the lists with
-- "mdview-tab:refresh": the relay keeps no controls for later, and it needs
-- nothing new for any of it.
--
-- Switching only moves Neovim; the preview then follows the document in front
-- through the usual BufEnter push.
--
-- Which buffers belong to a tabpage (group bar): the ones shown in one of its
-- windows, and the ones that were shown there before (recorded on
-- BufWinEnter), as long as they are still listed. Neovim itself has no such
-- notion; this is what scope-style plugins mean by it.

local api = vim.api

local notify = require("lib.nvim.notify").create("").notify

local M = {}

M.PREFIX = "mdview-tab:"
M.REFRESH = "refresh"
--- At most this many tabs go into one message.
M.MAX_TABS = 100
--- At most this many buffers go into one message (per group, for the group bar).
M.MAX_BUFS = 200
--- Changes within this window are sent once (`:tabonly` closes many at a time).
M.DEBOUNCE_MS = 30
--- What can change a list or a label.
M.EVENTS = {
  "TabNew",
  "TabClosed",
  "TabEnter",
  "WinEnter",
  "BufWinEnter",
  "BufFilePost",
  "WinClosed",
  "BufAdd",
  "BufDelete",
  "BufModifiedSet",
}

--- The config key of each bar, by the control field that carries it.
M.BARS = { tabs = "tab_bar", buffers = "buffer_bar", groups = "group_bar" }

---@class mdview.TabEntry
---@field id integer tabpage handle, stable while the tab lives
---@field nr integer tab number as `:tabnext` counts it
---@field name string file name (tail) of the buffer in the tab's current window
---@field md boolean that buffer is something the preview shows
---@field current boolean the current tabpage

---@class mdview.BufEntry
---@field id integer buffer number
---@field name string file name (tail)
---@field md boolean something the preview shows
---@field modified boolean has unsaved changes
---@field current boolean the buffer in front: of the current window (buffer bar), of the tab's current window (group bar)

---@class mdview.GroupEntry
---@field id integer tabpage handle
---@field nr integer tab number
---@field current boolean the current tabpage
---@field buffers mdview.BufEntry[]

---@param key string|nil one of the config keys in M.BARS; nil: any of them
---@return boolean
function M.enabled(key)
  local browser = require("mdview.config.browser").defaults
  if key then
    return browser[key] == true
  end
  for _, k in pairs(M.BARS) do
    if browser[k] == true then
      return true
    end
  end
  return false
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

---@param buf integer
---@return boolean
local function previewable(buf)
  local ok, md = pcall(require("mdview.helper.previewable").is, buf)
  return ok and md == true
end

---@param buf integer
---@param current boolean
---@return mdview.BufEntry
local function buf_entry(buf, current)
  return {
    id = buf,
    name = label(buf),
    md = previewable(buf),
    modified = vim.bo[buf].modified == true,
    current = current,
  }
end

-- ---- which buffers belong to a tabpage ---------------------------------------

--- Buffers shown in each tabpage, in the order they were first shown there.
---@type table<integer, integer[]>
local seen = {}

---@param tab integer
---@param buf integer
---@return nil
function M.record(tab, buf)
  local list = seen[tab]
  if not list then
    list = {}
    seen[tab] = list
  end
  for _, b in ipairs(list) do
    if b == buf then
      return
    end
  end
  list[#list + 1] = buf
end

--- The buffers of `tab`: what it showed before, then what its windows show now
--- that was not recorded; listed buffers only, each once.
---@param tab integer
---@return integer[]
function M.buffers_of(tab)
  local out, have = {}, {}
  local function add(b)
    if not have[b] and api.nvim_buf_is_valid(b) and vim.bo[b].buflisted then
      have[b] = true
      out[#out + 1] = b
    end
  end
  local kept = {}
  for _, b in ipairs(seen[tab] or {}) do
    if api.nvim_buf_is_valid(b) then
      kept[#kept + 1] = b
      add(b)
    end
  end
  -- Forget wiped buffers: a buffer number is not reused, but the list should
  -- not grow without end over a long session.
  if seen[tab] then
    seen[tab] = kept
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
    add(api.nvim_win_get_buf(win))
  end
  return out
end

-- ---- the lists -----------------------------------------------------------------

--- The tabpages of this Neovim, in order.
---@return mdview.TabEntry[]
function M.list()
  local current = api.nvim_get_current_tabpage()
  local out = {}
  for nr, tab in ipairs(api.nvim_list_tabpages()) do
    if nr > M.MAX_TABS then
      break
    end
    local buf = api.nvim_win_get_buf(api.nvim_tabpage_get_win(tab))
    out[#out + 1] = {
      id = tab,
      nr = nr,
      name = label(buf),
      md = previewable(buf),
      current = tab == current,
    }
  end
  return out
end

--- The listed buffers, by number; the one in the current window is current.
---@return mdview.BufEntry[]
function M.buffer_list()
  local current = api.nvim_get_current_buf()
  local out = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if #out >= M.MAX_BUFS then
      break
    end
    if vim.bo[buf].buflisted then
      out[#out + 1] = buf_entry(buf, buf == current)
    end
  end
  return out
end

--- Each tabpage with its buffers; in each, the buffer of its current window is current.
---@return mdview.GroupEntry[]
function M.group_list()
  local current = api.nvim_get_current_tabpage()
  local live = {}
  local out = {}
  for nr, tab in ipairs(api.nvim_list_tabpages()) do
    live[tab] = true
    if nr <= M.MAX_TABS then
      local front = api.nvim_win_get_buf(api.nvim_tabpage_get_win(tab))
      local buffers = {}
      for _, buf in ipairs(M.buffers_of(tab)) do
        if #buffers >= M.MAX_BUFS then
          break
        end
        buffers[#buffers + 1] = buf_entry(buf, buf == front)
      end
      out[#out + 1] = { id = tab, nr = nr, current = tab == current, buffers = buffers }
    end
  end
  for tab in pairs(seen) do
    if not live[tab] then
      seen[tab] = nil
    end
  end
  return out
end

--- The control fields for the bars: a list for each bar that is on, `false`
--- for each that is off.
---@return table<string, any>
function M.fields()
  local browser = require("mdview.config.browser").defaults
  return {
    tabs = browser.tab_bar == true and M.list() or false,
    buffers = browser.buffer_bar == true and M.buffer_list() or false,
    groups = browser.group_bar == true and M.group_list() or false,
  }
end

--- Send the lists now (or, with every bar off, nothing).
---@param room string|nil # the room to send to; nil: every open preview
---@return boolean sent
function M.push(room)
  if not M.enabled() or not require("mdview.core.state").get_server() then
    return false
  end
  local control = require("mdview.adapter.control")
  local fields = M.fields()
  if room then
    return control.send(fields, room)
  end
  return control.broadcast(fields)
end

--- Remove one bar (`field`, a key of M.BARS), or every bar, from the open previews.
---@param field string|nil
---@return boolean sent
function M.clear(field)
  if not require("mdview.core.state").get_server() then
    return false
  end
  local fields = {}
  for f in pairs(M.BARS) do
    if field == nil or f == field then
      fields[f] = false
    end
  end
  return require("mdview.adapter.control").broadcast(fields)
end

local generation = 0

--- Send the lists after the current burst of changes.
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

-- ---- clicks ----------------------------------------------------------------------

--- Is `href` (from /nav) a message of a bar?
---@param href any
---@return boolean
function M.is_request(href)
  return type(href) == "string" and href:sub(1, #M.PREFIX) == M.PREFIX
end

-- A handle is a plain positive integer; anything else ("1e400", "0x10", "1.5")
-- is not one of ours.
---@param s string|nil
---@return integer|nil
local function handle_of(s)
  return s and s:match("^%d+$") and #s <= 9 and tonumber(s) or nil
end

--- What a click asks for: a tabpage, a buffer, or both (nil: not a click).
---@param arg string
---@return integer|nil tab
---@return integer|nil buf
---@return string|nil bar the config key of the bar it came from
local function parse_click(arg)
  local b = arg:match("^b(%d+)$")
  if b then
    return nil, handle_of(b), "buffer_bar"
  end
  local t, gb = arg:match("^(%d+)/(%d+)$")
  if t then
    local tab, buf = handle_of(t), handle_of(gb)
    if tab and buf then
      return tab, buf, "group_bar"
    end
    return nil
  end
  local tab = handle_of(arg)
  if tab then
    return tab, nil, "tab_bar"
  end
  return nil
end

--- Neovim is busy (typing, a command line, a pending operator): a switch from
--- outside would cut into it.
---@return string|nil mode
local function busy()
  local mode = api.nvim_get_mode()
  if mode.blocking or mode.mode:sub(1, 1) ~= "n" then
    return mode.mode
  end
  return nil
end

--- Show `buf` in the current window of the current tabpage, or move to a
--- window of it that already shows it.
---@param buf integer
---@return nil
local function show_buffer(buf)
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_buf(win) == buf then
      api.nvim_set_current_win(win)
      return
    end
  end
  vim.cmd.buffer(buf)
end

--- Act on a message of a bar from the preview watching `room`.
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
  local tab, buf, bar = parse_click(arg)
  if not bar then
    -- Not one of ours: show the lists as they are now.
    M.push(room)
    return
  end
  -- The tab number at the head of a group in the group bar is a plain tab click.
  if not (M.enabled(bar) or (bar == "tab_bar" and M.enabled("group_bar"))) then
    return
  end
  if (tab and not api.nvim_tabpage_is_valid(tab)) or (buf and not api.nvim_buf_is_valid(buf)) then
    -- Closed since the list was sent: show the lists as they are now.
    M.push(room)
    return
  end
  local here = (not tab or tab == api.nvim_get_current_tabpage()) and (not buf or buf == api.nvim_get_current_buf())
  if here then
    return
  end
  local mode = busy()
  if mode then
    -- The bars are set back to where Neovim is.
    pcall(require("mdview.adapter.control").send, {
      notice = "Neovim is busy (" .. mode .. "): switch once it is back in Normal mode",
    }, room)
    M.push(room)
    return
  end
  local ok, err = pcall(function()
    if tab and tab ~= api.nvim_get_current_tabpage() then
      api.nvim_set_current_tabpage(tab)
    end
    if buf then
      show_buffer(buf)
    end
  end)
  if not ok then
    notify("[mdview] " .. bar:gsub("_", " ") .. ": " .. tostring(err), vim.log.levels.WARN)
    M.push(room)
  end
end

--- Keep the bars current during the session; each event is gated on the
--- browser.*_bar keys, so `:MDView tabbar on` takes effect on a running
--- session. Which buffer was shown in which tabpage is recorded either way.
---@param group integer
---@return nil
function M.attach(group)
  local autocmd = require("lib.nvim.bindings.autocmd")
  -- Not BufEnter: the session's BufEnter features share one autocmd (the
  -- enter hub), and that one fires only for previewable buffers. Entering
  -- another window, or showing another buffer in one, is what changes a label.
  autocmd.create(M.EVENTS, function(ev)
    if ev.event == "BufWinEnter" then
      M.record(api.nvim_get_current_tabpage(), ev.buf)
    end
    M.schedule()
  end, {
    desc = "[mdview] Keep the tab bar (and the buffer and group bars) of the browser preview in step with Neovim",
    group = group,
  })
  -- What is on screen now belongs to its tabpage too.
  for _, tab in ipairs(api.nvim_list_tabpages()) do
    for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
      M.record(tab, api.nvim_win_get_buf(win))
    end
  end
end

---@private For tests: forget what was recorded.
function M._reset()
  seen = {}
end

return M
