---@module 'mdview.core.side_tabs'
-- Preview tabs of their own for a linked document (Ctrl/middle click on a link,
-- `browser.link_click`). Each has a room that Neovim feeds beside the one that
-- follows the active buffer; edits of that document reach it, and a write-back
-- from it goes to the buffer of its document.
--
-- Under `browser.behavior = "reuse"` the room is not the document's path: the
-- main tab's room is the path of the first document of the session, which would
-- collide. Otherwise every document has a room of its own already.

local api = vim.api
local notify = require("lib.nvim.notify").create("").notify

local M = {}

-- room -> document it shows (normalized path)
---@type table<string, string>
M._rooms = {}
-- room -> uv.now() of the browser start: a second click before the tab has
-- connected must not open it twice.
---@type table<string, integer>
M._opening = {}
local OPENING_MS = 5000
-- Tabs that were closed are forgotten: a room with no tab at two looks in a
-- row, this far apart.
M._prune_ms = 10000
local looked_at = nil
---@type table<string, boolean>
local missed = {}

---@return nil
function M.reset()
  M._rooms = {}
  M._opening = {}
  looked_at, missed = nil, {}
end

--- Forget the rooms whose tab is gone, so edits are not pushed to them for the
--- rest of the session. Asks the relay at most every `_prune_ms`.
---@return nil
function M.prune()
  if next(M._rooms) == nil then
    return
  end
  local now = (vim.uv or vim.loop).now()
  if looked_at and now - looked_at < M._prune_ms then
    return
  end
  looked_at = now
  require("mdview.adapter.ws_client").tab_rooms(function(tabs)
    if not tabs then
      return
    end
    for room in pairs(M._rooms) do
      local opening = M._opening[room] and now - M._opening[room] < OPENING_MS
      if opening or vim.tbl_contains(tabs, room) then
        missed[room] = nil
      elseif missed[room] then
        M._rooms[room], M._opening[room], missed[room] = nil, nil, nil
      else
        missed[room] = true
      end
    end
  end)
end

--- Is `room` a tab this module opened?
---@param room string
---@return boolean
function M.is_side(room)
  return M._rooms[room] ~= nil
end

--- Is `room` named like a room of this module (also one of another instance,
--- on a shared relay)?
---@param room string
---@return boolean
function M.is_side_name(room)
  return room:match("^tab%d*:") ~= nil
end

--- The rooms of the tabs that show `path`.
---@param path string
---@return string[]
function M.rooms_for(path)
  local list = {}
  for room, shown in pairs(M._rooms) do
    if shown == path then
      list[#list + 1] = room
    end
  end
  table.sort(list)
  return list
end

--- Every room of a side tab.
---@return string[]
function M.rooms()
  local list = vim.tbl_keys(M._rooms)
  table.sort(list)
  return list
end

--- The loaded buffer of `path`, loading it without showing it when needed.
---@param path string
---@return integer|nil buf
---@return string|nil err
function M.load(path)
  local buf = vim.fn.bufadd(path)
  if not api.nvim_buf_is_loaded(buf) then
    local ok, err = pcall(vim.fn.bufload, buf)
    if not ok then
      return nil, tostring(err)
    end
    vim.bo[buf].buflisted = true
  end
  -- bufload() runs the read autocommands, but a buffer that is not shown can
  -- end up without a filetype.
  if vim.bo[buf].filetype == "" then
    local ft = vim.filetype.match({ buf = buf })
    if ft then
      vim.bo[buf].filetype = ft
    end
  end
  return buf
end

-- The path as the buffer of the document has it: Neovim resolves symlinks (and
-- "..") in buffer names, and that name is what later edits are matched by.
---@internal
---@param path string
---@return string
local function canonical(path)
  local buf = M.load(path)
  local name = buf and api.nvim_buf_get_name(buf) or ""
  return name ~= "" and require("mdview.helper.normalize").path(name) or path
end

---@internal
---@param room string
---@param path string
---@return boolean ok
local function show_in(room, path)
  local buf, err = M.load(path)
  if not buf or not require("mdview.helper.previewable").is(buf) then
    notify(("[mdview] cannot preview %s: %s"):format(path, err or "not a file mdview previews"), vim.log.levels.WARN)
    return false
  end
  M._rooms[room] = path
  require("mdview.bindings.autocmds.live_push").push_buffer_changes(buf, { room = room, side = true, full = true })
  return true
end

--- Show `path` in the side tab `room` (a plain link click inside it).
---@param room string
---@param path string # normalized document path
---@return nil
function M.navigate(room, path)
  show_in(room, canonical(path))
end

---@internal
---@param path string
---@return string
local function room_for_new(path)
  if (require("mdview.config.browser").defaults.behavior or "reuse") ~= "reuse" then
    return path
  end
  local existing = M.rooms_for(path)[1]
  if existing then
    return existing
  end
  local room, n = "tab:" .. path, 1
  while M._rooms[room] do
    n = n + 1
    room = ("tab%d:%s"):format(n, path)
  end
  return room
end

---@internal
---@param room string
---@return nil
local function start_browser(room)
  local browser = require("mdview.config.browser").defaults
  local launcher = require("mdview.bindings.usrcmds.start.server.launcher")
  local url = launcher.resolve_browser_url({ key = room })
  -- A tab for one linked document is never taken over by a later session.
  if not url:find("&reuse=0", 1, true) then
    url = url .. "&reuse=0"
  end
  if browser.require_display and not launcher.has_display() then
    notify("[mdview] no display available, open the tab yourself: " .. url, vim.log.levels.WARN)
    return
  end
  -- No handle is kept and nothing stops the session when this one ends: the
  -- session belongs to the main tab.
  require("mdview.adapter.control").await_tab(room)
  local ok, handle = pcall(require("mdview.adapter.browser").open, url, {
    open_mode = browser.open_mode,
    focus = browser.focus,
    browser_cmd = require("mdview.config.browser").get_resolved_cmd(),
    browser_args = browser.browser_args,
  })
  if not ok or not handle then
    notify(("[mdview] failed to open browser: %s"):format(tostring(handle)), vim.log.levels.ERROR)
  end
end

--- Open `path` in a preview tab of its own. A tab that already shows it gets
--- the current text instead of a second one.
---@param path string # normalized document path
---@param from string # room of the tab whose link was clicked
---@return nil
function M.open(path, from)
  path = canonical(path)
  local room = room_for_new(path)
  if not show_in(room, path) then
    return
  end
  -- "new_tab" must not open another tab when this buffer is entered later.
  require("mdview.bindings.autocmds.buffer_switch")._opened[path] = true
  require("mdview.adapter.ws_client").tab_rooms(function(tabs)
    if tabs and vim.tbl_contains(tabs, room) then
      M._opening[room] = nil
      require("mdview.adapter.control").send({ notice = "Already open in another tab", noticeKind = "warn" }, from)
      return
    end
    local now = (vim.uv or vim.loop).now()
    if M._opening[room] and now - M._opening[room] < OPENING_MS then
      return
    end
    M._opening[room] = now
    start_browser(room)
  end)
end

return M
