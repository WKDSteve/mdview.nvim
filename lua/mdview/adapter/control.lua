---@module 'mdview.adapter.control'
-- Live preview-control updates: push small JSON control objects (cursor mode,
-- zoom factor) to the open preview tab so runtime commands (:MDView cursor,
-- :MDView zoom) take effect without reloading the tab. Routed to the same room
-- the tab watches — the preview key in "reuse" behavior, otherwise the current
-- buffer's path — matching live_push's target resolution.

local ws_client = require("mdview.adapter.ws_client")
local target_key = require("mdview.helper.target_key")
local utf8_text = require("mdview.helper.utf8_text")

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
  theme = true,
  highlighter = true,
  externalLinks = true,
  linkClick = true,
  syncCheckboxes = true,
  syncFields = true,
  controls = true,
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
-- controls for later. What is sent in that window is kept and sent again, in
-- order, for the tabs that missed it.
--
-- The relay numbers the tabs as they join and answers each POST /control with
-- the numbers of the tabs that got it. Before the tab is opened Neovim asks
-- for the number of the room's newest tab (`after`): a tab with a higher one
-- is the new tab, a lower one a tab that was there already (a second tab in
-- the same room). Once a new tab is there, the controls that reached none are
-- sent again, to the new tabs only (`after`), so the old tab does not get one
-- twice. A control the new tab got live is not sent again: twice,
-- `sourceView = "toggle"` undoes itself, and sent again while the page
-- reloads it is lost, the page boots in the other view.
--
-- A relay before v0.4.16 says neither (features.lua, `control_answer`); then
-- every kept control is sent again once the relay reports a tab for the room,
-- as before. Sent again, a control that sets something sets the same, one that
-- comes with the ones before it (`sourceView = "toggle"` after `true`) too;
-- but a bar list from before a buffer changed would replace the current one
-- for a moment. A field that is the whole state of something (WHOLE) is
-- therefore sent again only in the last control that has it, kept for the new
-- tab or not.
--
-- Not told apart: a tab that was there already and is loaded again while the
-- new one opens counts as a new tab; and a control sent again reaches the new
-- tab after the ones it got live (a second tab in the room).
M.AWAIT_POLL_MS = 300
M.AWAIT_LIMIT_MS = 20000
-- How long await_tab waits for the newest tab of the room (a local request).
M.BASELINE_TIMEOUT_MS = 500
local KEPT = 50

--- The fields whose latest value says all: the lists of the bars (core/tab_bar)
--- and the open files and the folders of the file dialog (core/file_picker).
local WHOLE =
  { tabs = true, buffers = true, groups = true, caseDir = true, openFiles = true, filePlaces = true, settings = true }

---@class mdview.control.Kept
---@field json string
---@field fields table
---@field answered boolean # the relay answered the POST (or it failed, or was dropped)
---@field at integer # when it was sent
---@field tabs integer[]|nil # the tabs that got it; nil: the relay did not say
---@field dropped boolean|nil # a newer control replaced it before it was sent

---@class mdview.control.Awaiting
---@field sent mdview.control.Kept[]
---@field till integer
---@field polling boolean
---@field after integer|false|nil # the newest tab of the room before; nil: not known yet; false: the relay does not say

---@type table<string, mdview.control.Awaiting>
local awaiting = {}

--- `fields` as JSON, or nil. A buffer list, a file list, ... carries names, and
--- one that is not UTF-8 would cost the tab its connection.
---@param fields table
---@return string|nil
local function encode(fields)
  local ok, json = pcall(vim.json.encode, fields)
  return ok and type(json) == "string" and utf8_text.repair(json) or nil
end

local function now()
  return (vim.uv or vim.loop).now()
end

--- The controls of `sent` to send again, those `include` takes: each WHOLE
--- field only in the last control of all that has it; a control left with
--- nothing is not sent.
---@param sent mdview.control.Kept[]
---@param include fun(kept: mdview.control.Kept): boolean
---@return string[]
local function replay(sent, include)
  local last = {}
  for i, kept in ipairs(sent) do
    for name in pairs(kept.fields) do
      if WHOLE[name] then
        last[name] = i
      end
    end
  end
  local out = {}
  for i, kept in ipairs(sent) do
    if include(kept) then
      local rest, dropped = {}, false
      for name, value in pairs(kept.fields) do
        if WHOLE[name] and last[name] ~= i then
          dropped = true
        else
          rest[name] = value
        end
      end
      if not dropped then
        out[#out + 1] = kept.json
      elseif next(rest) ~= nil then
        -- The callers' own tables, not decoded JSON (that would turn an empty
        -- list into {}).
        local json = encode(rest)
        if json then
          out[#out + 1] = json
        end
      end
    end
  end
  return out
end

---@param kept mdview.control.Kept
---@param after integer
---@return boolean # a tab that joined after `after` got it
local function reached_new(kept, after)
  for _, seq in ipairs(kept.tabs or {}) do
    if seq > after then
      return true
    end
  end
  return false
end

--- What to do now, given what the relay reports: nil to ask again later, else
--- the controls to send again and the `after` to send them with.
---@param room string
---@param entry mdview.control.Awaiting
---@param rooms string[]|nil
---@param seqs table<string, integer>|nil
---@return string[]|nil jsons
---@return integer|nil after
local function decide(room, entry, rooms, seqs)
  for _, kept in ipairs(entry.sent) do
    -- A POST that hangs holds the others no longer than its lane does.
    if not kept.answered and now() - kept.at < ws_client.LANE_STALL_MS then
      return nil
    end
  end
  local after = entry.after
  if after == nil then
    return nil
  end
  if after == false or seqs == nil then
    if not (rooms and vim.tbl_contains(rooms, room)) then
      return nil
    end
    return replay(entry.sent, function(kept)
      return not kept.dropped
    end)
  end
  if (seqs[room] or 0) <= after then
    return nil
  end
  return replay(entry.sent, function(kept)
    return not kept.dropped and not reached_new(kept, after)
  end), after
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
    ws_client.tab_status(function(rooms, seqs)
      if awaiting[room] ~= entry then
        return
      end
      local jsons, after = decide(room, entry, rooms, seqs)
      if not jsons then
        poll(room, entry)
        return
      end
      awaiting[room] = nil
      for _, json in ipairs(jsons) do
        ws_client.send_control(room, json, after and { after = after } or nil)
      end
    end)
  end, M.AWAIT_POLL_MS)
end

--- A browser tab for `room` is being opened. Call it before the tab is: the
--- relay is asked for the room's newest tab so far.
---@param room string|nil
---@return nil
function M.await_tab(room)
  if type(room) ~= "string" or room == "" then
    return
  end
  local entry = { sent = {}, till = now() + M.AWAIT_LIMIT_MS, polling = false }
  awaiting[room] = entry
  -- At once, before the tab can join: asked later, the new tab would be one
  -- of the old ones.
  local seqs, answered = ws_client.tab_seqs_now(M.BASELINE_TIMEOUT_MS)
  if answered then
    entry.after = seqs and (seqs[room] or 0) or false
    return
  end
  ws_client.tab_status(function(rooms, later)
    if awaiting[room] == entry and entry.after == nil then
      -- No answer at all: send again as with an older relay rather than never.
      entry.after = (rooms and later) and (later[room] or 0) or false
    end
  end)
end

---@param room string
---@param json string # `fields`, encoded
---@param fields table
local function deliver(room, json, fields)
  local entry = awaiting[room]
  if not entry then
    ws_client.send_control(room, json)
    return
  end
  ---@type mdview.control.Kept
  local kept = { json = json, fields = fields, answered = false, at = now() }
  entry.sent[#entry.sent + 1] = kept
  if #entry.sent > KEPT then
    table.remove(entry.sent, 1)
  end
  ws_client.send_control(room, json, {
    on_answer = function(tabs)
      kept.answered, kept.tabs = true, tabs
    end,
    on_drop = function()
      kept.answered, kept.dropped = true, true
    end,
  })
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

--- The room that also gets what is sent without naming one (`M.also`).
---@type string|nil
local also_room = nil

--- Run `fn`; what it sends without naming a room goes to `room` too. For a
--- request of the page: the tab that asked may not be the one of the current
--- buffer.
---@param room string
---@param fn fun()
---@return nil
function M.also(room, fn)
  local before = also_room
  also_room = room
  local ok, err = pcall(fn)
  also_room = before
  if not ok then
    error(err, 0)
  end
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
  local named = type(room) == "string" and room ~= ""
  local key = named and room or target_key.resolve(0) or also_room
  if not key then
    return false
  end
  local json = encode(fields)
  if not json then
    return false
  end
  local reached = { [key] = true }
  deliver(key, json, fields)
  if not named and for_side_tabs(fields) then
    for _, side in ipairs(require("mdview.core.side_tabs").rooms()) do
      if not reached[side] then
        reached[side] = true
        deliver(side, json, fields)
      end
    end
  end
  -- The tabs of other display languages follow the controls of the preview (zoom, cursor, overlays); the badge of the
  -- display language belongs to one room and is not repeated.
  if fields.displayLang == nil then
    for _, follower in ipairs(require("mdview.core.lang_rooms").followers(key)) do
      reached[follower] = true
      deliver(follower, json, fields)
    end
  end
  if not named and also_room and not reached[also_room] then
    deliver(also_room, json, fields)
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
