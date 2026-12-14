---@module 'mdview.adapter.control'
-- Live preview-control updates: push small JSON control objects (cursor mode,
-- zoom factor) to the open preview tab so runtime commands (:MDView cursor,
-- :MDView zoom) take effect without reloading the tab. Routed to the same room
-- the tab watches — the preview key in "reuse" behavior, otherwise the current
-- buffer's path — matching live_push's target resolution.

local ws_client = require("mdview.adapter.ws_client")
local target_key = require("mdview.helper.target_key")

local M = {}

-- Controls that are about how the preview looks, not about the document under
-- the cursor: the tabs of their own (core/side_tabs) follow them.
local SIDE_FIELDS = {
  zoom = true,
  editBlocks = true,
  blankLines = true,
  images = true,
  overlay = true,
  overlays = true,
  clickCursor = true,
}

---@internal
---@param fields table
---@return boolean
local function for_side_tabs(fields)
  for name in pairs(fields) do
    if not SIDE_FIELDS[name] then
      return false
    end
  end
  return true
end

-- A tab that was just opened is not connected yet, and the relay does not keep
-- controls for later. What is sent in that window is kept and sent again once
-- the relay reports the tab: as one control with the last value of each field.
-- The tab may have been connected for a while before the relay is asked, and
-- got all of it already; replaying each control on its own would take it back
-- through every older state (a bar list from before a buffer changed) after
-- the newest one.
M.AWAIT_POLL_MS = 300
M.AWAIT_LIMIT_MS = 20000
--- The relay's limit for one control (maxControlBodyBytes in native/server/main.go).
M.MAX_CONTROL_BYTES = 256 * 1024

---@alias mdview.control.Awaiting { fields: table|nil, till: integer, polling: boolean }

---@type table<string, mdview.control.Awaiting>
local awaiting = {}

local function now()
  return (vim.uv or vim.loop).now()
end

---@param room string
---@param entry mdview.control.Awaiting
local function poll(room, entry)
  vim.defer_fn(function()
    if awaiting[room] ~= entry then
      return
    end
    if not require("mdview.core.state").get_server() or now() > entry.till then
      awaiting[room] = nil
      return
    end
    ws_client.tab_rooms(function(rooms)
      if awaiting[room] ~= entry then
        return
      end
      if rooms and vim.tbl_contains(rooms, room) then
        awaiting[room] = nil
        local ok, json = pcall(vim.json.encode, entry.fields)
        if ok and type(json) == "string" and #json <= M.MAX_CONTROL_BYTES then
          ws_client.send_control(room, json)
        else
          -- Each field fitted on its own when it was sent: too big together
          -- (a long file list and the bar lists), one control per field.
          for name, value in pairs(entry.fields or {}) do
            local one_ok, one = pcall(vim.json.encode, { [name] = value })
            if one_ok and type(one) == "string" then
              ws_client.send_control(room, one)
            end
          end
        end
      else
        poll(room, entry)
      end
    end)
  end, M.AWAIT_POLL_MS)
end

--- A browser tab for `room` is being opened.
---@param room string|nil
---@return nil
function M.await_tab(room)
  if type(room) == "string" and room ~= "" then
    awaiting[room] = { fields = nil, till = now() + M.AWAIT_LIMIT_MS, polling = false }
  end
end

---@param room string
---@param json string # `fields`, encoded
---@param fields table
local function deliver(room, json, fields)
  ws_client.send_control(room, json)
  local entry = awaiting[room]
  if not entry then
    return
  end
  -- A later value of a field replaces the earlier one; the tables are the
  -- callers' own, not decoded JSON (that would turn an empty list into {}).
  entry.fields = vim.tbl_extend("force", entry.fields or {}, fields)
  if not entry.polling then
    entry.polling = true
    poll(room, entry)
  end
end

--- Forget the tabs being waited for (:MDView stop).
---@return nil
function M.reset()
  awaiting = {}
end

--- Send a live control update to the open preview tab.
--- No-op when no session is running or no target room can be resolved.
--- `fields` is the adapter's from then on: while a tab is awaited it is kept
--- for the replay, so build a new table for each call.
---@param fields table # e.g. { cursor = "caret" } or { zoom = 1.2 }
---@param room string|nil # room to send to; nil: the room of the current buffer
---@return boolean sent
function M.send(fields, room)
  if type(fields) ~= "table" or vim.tbl_isempty(fields) then
    return false
  end
  if not require("mdview.core.state").get_server() then
    return false
  end
  local key = (type(room) == "string" and room ~= "") and room or target_key.resolve(0)
  if not key then
    return false
  end
  local ok, json = pcall(vim.json.encode, fields)
  if not ok or type(json) ~= "string" then
    return false
  end
  deliver(key, json, fields)
  if not (type(room) == "string" and room ~= "") and for_side_tabs(fields) then
    for _, side in ipairs(require("mdview.core.side_tabs").rooms()) do
      if side ~= key then
        deliver(side, json, fields)
      end
    end
  end
  -- The tabs of other display languages follow the controls of the preview (zoom, cursor, overlays); the badge of the
  -- display language belongs to one room and is not repeated.
  if fields.displayLang == nil then
    for _, follower in ipairs(require("mdview.core.lang_rooms").followers(key)) do
      deliver(follower, json, fields)
    end
  end
  return true
end

--- Send a control update that concerns the editor rather than one document
--- (e.g. the cursor paragraph color after `:colorscheme`) to every open tab.
--- With `browser.behavior = "reuse"` that is the one tab, reached through
--- send()'s own routing. Otherwise every document has a tab of its own: the
--- update goes to the rooms Neovim pushed a document into this session (and to
--- the current buffer's room, should it not be among them yet), so it arrives
--- no matter which buffer is current -- also an unnamed one. Of those, only
--- the rooms the relay reports a connected tab for get it (one request per
--- tab, not per document ever edited); should the relay not answer that, all
--- of them do.
---@param fields table
---@return boolean sent # sent (or, with a tab per document, queued) to at least one room
function M.broadcast(fields)
  local behavior = require("mdview.config.browser").defaults.behavior or "reuse"
  if behavior == "reuse" then
    return M.send(fields)
  end
  if type(fields) ~= "table" or vim.tbl_isempty(fields) or not require("mdview.core.state").get_server() then
    return false
  end
  local rooms = require("mdview.bindings.autocmds.live_push").rooms()
  local current = target_key.resolve(0)
  if current and not vim.tbl_contains(rooms, current) then
    rooms[#rooms + 1] = current
  end
  if #rooms == 0 then
    return false
  end
  ws_client.tab_rooms(function(tabs)
    for _, room in ipairs(rooms) do
      if not tabs or vim.tbl_contains(tabs, room) then
        M.send(fields, room)
      end
    end
  end)
  return true
end

return M
