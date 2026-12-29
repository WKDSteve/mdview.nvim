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
--   "mdview-tab:close:<buf>"  close that buffer (refused with unsaved changes);
--                             also from the file dialog
--   "mdview-tab:discard:<buf>" close it and discard its unsaved changes
--   "mdview-tab:move:<buf>:<before>[:<tab>]" move that buffer right before
--                             buffer <before> (0: to the end) in both bars,
--                             and in the tabline order of <tab> (the group
--                             bar's row; none: the current tabpage)
--   "mdview-tab:sync"         bring every open preview up to date ("Sync")
--   "mdview-tab:files"        send the files of the cwd ("Open…", the explorer
--                             icon; core/file_picker)
--   "mdview-tab:files:case"   the same for browser.case_dir (the case icon)
--   "mdview-tab:files:doc"    the same for the folder of the document shown
--   "mdview-tab:files:dir:<dir>" the same for a folder typed into the explorer
--   "mdview-tab:open:<path>[:<where>][:bg]"  open one of them: in the current
--                             window, a tab or a split, or in the background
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
  -- A session restores the tabline order (`M.tab_order`) without an event of its own.
  "SessionLoadPost",
  "TabNew",
  "TabClosed",
  "TabEnter",
  "WinEnter",
  "BufWinEnter",
  "BufFilePost",
  "WinClosed",
  "BufAdd",
  "BufDelete",
  -- The file dialog names Neovim's cwd.
  "DirChanged",
}

--- The User event a buffer line sends after a buffer was moved in its tabline
--- order (ui.nvim's tabufline state); the bars follow it.
M.REORDERED = "UiTablineReordered"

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
---@field stale boolean|nil unsaved changes and the file changed on disk
---@field current boolean the buffer in front: of the current window (buffer bar), of the tab's current window (group bar)
---@field group mdview.BufferGroupInfo|nil the group it belongs to (core/buffer_groups); only with two groups or more open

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
    stale = require("mdview.bindings.autocmds.auto_reload").is_stale(buf) or nil,
    current = current,
    group = require("mdview.core.buffer_groups").entry(buf),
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

--- Give each listed buffer that belongs to no tabpage yet to `tab`: one that
--- was listed but never shown in a window (`nvim a.md b.md`, `:badd`, a
--- buffer listed before the session started). It stays there afterwards.
---@param tab integer
---@return nil
function M.adopt(tab)
  local owned = {}
  for t, list in pairs(seen) do
    -- A closed tabpage keeps nothing: its buffers go to `tab`.
    if api.nvim_tabpage_is_valid(t) then
      for _, b in ipairs(list) do
        owned[b] = true
      end
    end
  end
  for _, t in ipairs(api.nvim_list_tabpages()) do
    for _, win in ipairs(api.nvim_tabpage_list_wins(t)) do
      owned[api.nvim_win_get_buf(win)] = true
    end
    -- A buffer in a tabline order belongs to that tab (`M.buffers_of`).
    for _, b in ipairs(M.tab_order(t) or {}) do
      owned[b] = true
    end
  end
  for _, b in ipairs(api.nvim_list_bufs()) do
    if not owned[b] and vim.bo[b].buflisted then
      M.record(tab, b)
    end
  end
end

-- ---- the order of the buffers --------------------------------------------------

--- The order the bars show the buffers in, once one was moved in a bar
--- (`M.move`): buffer numbers, for this session. Empty: the order of `:ls`.
--- One order for both bars; a buffer not in it (newer than the last move)
--- comes after those that are, by number, which is where a new buffer goes.
--- A tabpage with a tabline order of its own (`M.tab_order`) goes by that
--- first.
---@type integer[]
local order = {}

--- The tabline order of `tab`: `vim.t[tab].bufs`, the per-tab list a buffer
--- line such as ui.nvim's or NvChad's keeps (a buffer is added at the end,
--- its keymaps move one, a session restores it). Valid listed buffers only,
--- each once; nil when the tabpage has no such list.
---@param tab integer
---@return integer[]|nil
function M.tab_order(tab)
  local ok, list = pcall(api.nvim_tabpage_get_var, tab, "bufs")
  if not ok or type(list) ~= "table" then
    return nil
  end
  local out, have = {}, {}
  for _, b in ipairs(list) do
    if
      type(b) == "number"
      and b > 0
      and b % 1 == 0
      and not have[b]
      and api.nvim_buf_is_valid(b)
      and vim.bo[b].buflisted
    then
      have[b] = true
      out[#out + 1] = b
    end
  end
  return out
end

--- `bufs` with those in `first` (a tabline order) first, in its order, then
--- the rest as `M.sort` has them. A buffer of `first` not in `bufs` is left
--- out. A new list.
---@param first integer[]|nil
---@param bufs integer[]
---@return integer[]
local function tabline_first(first, bufs)
  if not first or #first == 0 then
    return M.sort(bufs)
  end
  local wanted = {}
  for _, b in ipairs(bufs) do
    wanted[b] = true
  end
  local out, have = {}, {}
  for _, b in ipairs(first) do
    if wanted[b] then
      have[b] = true
      out[#out + 1] = b
    end
  end
  local rest = {}
  for _, b in ipairs(bufs) do
    if not have[b] then
      rest[#rest + 1] = b
    end
  end
  for _, b in ipairs(M.sort(rest)) do
    out[#out + 1] = b
  end
  return out
end

--- Move `buf` right before `before` (nil: to the end) in the tabline order
--- of `tab`, if it has one with `buf` (and `before`) in it.
---@param tab integer
---@param buf integer
---@param before integer|nil
---@return boolean changed
local function move_in_tabline(tab, buf, before)
  local ok, list = pcall(api.nvim_tabpage_get_var, tab, "bufs")
  if not ok or type(list) ~= "table" then
    return false
  end
  local rest, from = {}, nil
  for i, b in ipairs(list) do
    if b == buf then
      from = from or i
    else
      rest[#rest + 1] = b
    end
  end
  if not from then
    return false
  end
  local at = #rest + 1
  if before then
    at = nil
    for i, b in ipairs(rest) do
      if b == before then
        at = i
        break
      end
    end
    if not at then
      return false
    end
  end
  table.insert(rest, at, buf)
  if vim.deep_equal(rest, list) then
    return false
  end
  return pcall(api.nvim_tabpage_set_var, tab, "bufs", rest)
end

--- `bufs` in the order of the bars (see `order`), in place; returns it.
---@param bufs integer[]
---@return integer[]
function M.sort(bufs)
  local pos = {}
  for i, b in ipairs(order) do
    pos[b] = i
  end
  local n = #order
  table.sort(bufs, function(a, b)
    return (pos[a] or n + a) < (pos[b] or n + b)
  end)
  return bufs
end

--- Move buffer `buf` right before buffer `before` (nil: to the end) in the
--- order of the bars, and send the lists. Both must be listed buffers. With
--- a tabline order (`M.tab_order`), the move goes into that of `tab` (the
--- row it was dragged in; nil: the current tabpage) too, and the tabline is
--- redrawn: Neovim and the preview show the same order.
---@param buf integer
---@param before integer|nil
---@param tab integer|nil
---@return boolean moved
function M.move(buf, before, tab)
  local function listed(b)
    return b and b > 0 and api.nvim_buf_is_valid(b) and vim.bo[b].buflisted
  end
  if not listed(buf) or before == buf or (before and not listed(before)) then
    return false
  end
  local current = api.nvim_get_current_tabpage()
  if not (tab and api.nvim_tabpage_is_valid(tab)) then
    tab = current
  end
  -- From the order the buffer bar shows, so a move lands where it was dropped.
  local listed_bufs = {}
  for _, b in ipairs(api.nvim_list_bufs()) do
    if listed(b) then
      listed_bufs[#listed_bufs + 1] = b
    end
  end
  local all = {}
  for _, b in ipairs(tabline_first(M.tab_order(current), listed_bufs)) do
    if b ~= buf then
      all[#all + 1] = b
    end
  end
  local at = #all + 1
  for i, b in ipairs(all) do
    if b == before then
      at = i
      break
    end
  end
  table.insert(all, at, buf)
  order = all
  if move_in_tabline(tab, buf, before) then
    pcall(vim.cmd, "redrawtabline")
    if tab == current then
      -- What ui.nvim's own movers announce (its tabufline state), so a host
      -- that keeps an order of its own over the tabline can set it again.
      pcall(api.nvim_exec_autocmds, "User", {
        pattern = M.REORDERED,
        modeline = false,
        data = { bufnr = buf },
      })
    end
  end
  M.schedule()
  return true
end

--- The buffers of `tab`: its tabline order (`M.tab_order`), what it showed
--- before and what its windows show now; listed buffers only, each once. In
--- the tabline order first, then in the order of the bars (`:ls` unless a
--- buffer was moved, `M.sort`).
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
  local first = M.tab_order(tab)
  for _, b in ipairs(first or {}) do
    add(b)
  end
  return tabline_first(first, out)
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

--- The listed buffers: those of the current tabpage's tabline order
--- (`M.tab_order`) first, in it, then the rest in the order of the bars
--- (`M.sort`); the one in the current window is current.
---@return mdview.BufEntry[]
function M.buffer_list()
  local current = api.nvim_get_current_buf()
  local bufs = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if vim.bo[buf].buflisted then
      bufs[#bufs + 1] = buf
    end
  end
  local out = {}
  for _, buf in ipairs(tabline_first(M.tab_order(api.nvim_get_current_tabpage()), bufs)) do
    if #out >= M.MAX_BUFS then
      break
    end
    out[#out + 1] = buf_entry(buf, buf == current)
  end
  return out
end

--- Each tabpage with its buffers; in each, the buffer of its current window is current.
---@return mdview.GroupEntry[]
function M.group_list()
  local current = api.nvim_get_current_tabpage()
  M.adopt(current)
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
  -- One pass over the listed buffers for the colors of both bars.
  require("mdview.core.buffer_groups").snapshot()
  return {
    tabs = browser.tab_bar == true and M.list() or false,
    buffers = browser.buffer_bar == true and M.buffer_list() or false,
    groups = browser.group_bar == true and M.group_list() or false,
    -- The case icon of the group bar: the folder's name as a label, or false.
    caseDir = browser.group_bar == true and require("mdview.core.file_picker").case_label() or false,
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
  local sent
  if room then
    sent = control.send(fields, room)
  else
    sent = control.broadcast(fields)
  end
  -- The × of the file dialog follows the same changes.
  require("mdview.core.file_picker").refresh(room)
  return sent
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
  -- An editor window, not the file tree that may be focused (E1513).
  pcall(require("mdview.core.target_win").focus)
  vim.cmd.buffer(buf)
end

--- The listed buffer window `win` shows instead of `buf`: its alternate
--- buffer (`#`, what `:b#` goes back to), else the one used last (`lastused`
--- counts seconds, so a tie goes to the newer buffer), else a new empty one
--- when `buf` is the only one.
---@param win integer
---@param buf integer
---@return integer
local function replacement(win, buf)
  local alt = api.nvim_win_call(win, function()
    return vim.fn.bufnr("#")
  end)
  if alt > 0 and alt ~= buf and vim.bo[alt].buflisted then
    return alt
  end
  local best, used = nil, -1
  for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
    if info.bufnr ~= buf and (info.lastused > used or (info.lastused == used and info.bufnr > best)) then
      best, used = info.bufnr, info.lastused
    end
  end
  return best or api.nvim_create_buf(true, false)
end

--- Close buffer `buf` (the × in the buffer or group bar, or in the file dialog); `discard`: also when
--- it has unsaved changes, which are then lost (`:bdelete!`). The windows that
--- show it stay open and show another buffer.
---@param room string
---@param buf integer|nil
---@param discard boolean
---@param quiet? boolean no message about this one (the caller sums up)
---@return boolean closed
function M.close_buffer(room, buf, discard, quiet)
  if not (M.enabled("buffer_bar") or M.enabled("group_bar")) then
    return false
  end
  local control = require("mdview.adapter.control")
  --- `kind`: "ok", "warn" or "error" (the color of the message in the preview).
  local function tell(message, kind)
    if quiet then
      return
    end
    pcall(control.send, { notice = message, noticeKind = kind }, room)
  end
  if not buf or not api.nvim_buf_is_valid(buf) or not vim.bo[buf].buflisted then
    -- Closed since the list was sent: show the lists as they are now.
    M.push(room)
    return false
  end
  local mode = busy()
  if mode then
    require("mdview.core.busy").notice(room, mode, "close it once Neovim is back in Normal mode", function()
      M.close_buffer(room, buf, discard, quiet)
    end)
    return false
  end
  local name = label(buf)
  if vim.bo[buf].modified and not discard then
    tell(name .. " has unsaved changes: not closed", "warn")
    M.push(room)
    return false
  end
  local ok, err = pcall(function()
    for _, win in ipairs(api.nvim_list_wins()) do
      if api.nvim_win_get_buf(win) == buf then
        api.nvim_win_set_buf(win, replacement(win, buf))
      end
    end
    vim.cmd((discard and "bdelete! " or "bdelete ") .. buf)
  end)
  if not ok then
    tell(name .. " not closed: " .. tostring(err), "error")
    M.push(room)
    return false
  end
  tell(discard and (name .. " closed, its changes discarded") or (name .. " closed"), "ok")
  return true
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
  -- The button of a "Neovim is busy" message: leave the mode, redo the request.
  if arg == "act:" .. require("mdview.core.busy").ACTION then
    require("mdview.core.busy").act(room)
    return
  end
  -- "Sync" at the start of the group bar.
  if arg == "sync" then
    if M.enabled("buffer_bar") or M.enabled("group_bar") then
      local reload = require("mdview.bindings.autocmds.auto_reload")
      local result = reload.sync_all()
      pcall(require("mdview.adapter.control").send, {
        notice = reload.describe(result),
        noticeKind = #result.stale > 0 and "warn" or "ok",
      }, room)
    end
    return
  end
  -- The file explorer: "Open…" of the buffer bar, the icons of the group bar.
  if arg == "files" or arg:sub(1, 6) == "files:" or arg:sub(1, 5) == "open:" then
    if M.enabled("buffer_bar") or M.enabled("group_bar") then
      local picker = require("mdview.core.file_picker")
      if arg:sub(1, 5) == "files" then
        picker.request(room, arg)
      else
        picker.open(room, arg:sub(6))
      end
    end
    return
  end
  -- A buffer dragged (or moved with Alt+arrow) in the buffer or group bar.
  local moved, before, in_tab = arg:match("^move:(%d+):(%d+)$")
  if not moved then
    moved, before, in_tab = arg:match("^move:(%d+):(%d+):(%d+)$")
  end
  if moved then
    if M.enabled("buffer_bar") or M.enabled("group_bar") then
      local b = handle_of(before)
      if not M.move(handle_of(moved) or 0, b ~= 0 and b or nil, handle_of(in_tab)) then
        -- A buffer closed since the list was sent: show the lists as they are.
        M.push(room)
      end
    end
    return
  end
  -- An entry of the right-click menu of a bar or of the file dialog.
  if arg:sub(1, 3) == "do:" then
    if M.enabled("buffer_bar") or M.enabled("group_bar") then
      require("mdview.core.bar_actions").handle(room, arg:sub(4))
    end
    return
  end
  local action, closed = arg:match("^(%a+):(%d+)$")
  if action == "close" or action == "discard" then
    M.close_buffer(room, handle_of(closed), action == "discard")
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
    require("mdview.core.busy").notice(room, mode, "switch once it is back in Normal mode", function()
      M.handle(room, href)
    end)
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
    if ev.event == "BufWinEnter" or ev.event == "BufAdd" then
      -- BufAdd: a buffer added to the list belongs to the tab it was added
      -- in, also before (or without) it is shown there.
      M.record(api.nvim_get_current_tabpage(), ev.buf)
    end
    M.schedule()
  end, {
    desc = "[mdview] Keep the tab bar (and the buffer and group bars) of the browser preview in step with Neovim",
    group = group,
  })
  -- A change of 'modified' shows in the labels: BufModifiedSet, which Neovim 0.13 removed.
  autocmd.on_modified(function()
    M.schedule()
  end, {
    desc = "[mdview] The bars follow a change of 'modified'",
    group = group,
  })
  -- A buffer moved in the tabline (`vim.t.bufs`): no autocmd fires for a
  -- tabpage variable, but a buffer line that moves one says so.
  autocmd.create("User", function()
    M.schedule()
  end, {
    pattern = M.REORDERED,
    desc = "[mdview] The buffer and group bars follow a buffer moved in the tabline",
    group = group,
  })
  -- What is on screen now belongs to its tabpage too.
  for _, tab in ipairs(api.nvim_list_tabpages()) do
    for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
      M.record(tab, api.nvim_win_get_buf(win))
    end
  end
  -- The listed buffers no window shows (opened before the session started):
  -- the current tabpage's, so the group bar lists them right away.
  M.adopt(api.nvim_get_current_tabpage())
end

---@private For tests: forget what was recorded.
function M._reset()
  seen = {}
  order = {}
end

return M
