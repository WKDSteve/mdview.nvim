---@module 'mdview.core.closed_document'
--- A document that is closed in Neovim is not shown any more.
---
--- The preview moves on when another previewable buffer is entered. Closing the
--- last one enters none: Neovim puts an empty, unnamed buffer in its place, and
--- the page kept the text of a file nobody has open. So after a buffer is
--- deleted this module looks at the rooms Neovim pushed a document into. One
--- whose document has no buffer left gets
---
---   * the document that took its place, where the tab follows the active buffer
---     (`browser.behavior = "reuse"`) and a window of the tabpage shows one;
---   * else a sentence that no document is open. The room is forgotten with it:
---     a write-back from the page finds no document (adapter/inbound_poll), and a
---     tab that reloads is seeded with the sentence.
---
--- The sentence is ordinary content, so it needs nothing new in the page.
---
--- A pin on a closed document is released: it would hold the tab on nothing. The
--- tabs of other display languages go with the tab they follow. A tab of its own
--- for a linked document (core/side_tabs) keeps it: its buffer is loaded again
--- when the tab needs it. Generated views clear their room themselves.

local api = vim.api

local notify = require("lib.nvim.notify").create("").notify

local M = {}

--- What the page says. No markup: a room of a code file shows it as it is.
M.TEXT = "No document is open in Neovim. Open a file there to see it here."
--- A page that showed a picture goes by the name of its document; this one,
--- next to the picture, makes it a text again.
M.NAME = "No document.md"

--- The rooms that were told so, by the document they showed; until a document is
--- put into them again (`live_push.announce_document`).
---@type table<string, string>
local told = {}

---@param room string
---@return string|nil path the document that was closed
function M.closed_in(room)
  return told[room]
end

--- `room` shows a document again.
---@param room string
---@return nil
function M.reopened(room)
  told[room] = nil
end

---@return nil
function M.reset()
  told = {}
end

---@param buf integer
---@return string|nil
local function doc_of(buf)
  local name = api.nvim_buf_get_name(buf)
  return name ~= "" and require("mdview.helper.normalize").path(name) or nil
end

--- The documents that are open: a buffer that is listed or loaded. `:bdelete`
--- leaves one that is neither.
---@return table<string, true>
local function open_documents()
  local out = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(buf) or vim.bo[buf].buflisted then
      local doc = doc_of(buf)
      if doc then
        out[doc] = true
      end
    end
  end
  return out
end

--- The document in front: the current buffer, else one another window of the
--- tabpage shows (the focus is in a file tree or a terminal).
---@return integer|nil buf
local function in_front()
  local previewable = require("mdview.helper.previewable")
  local current = api.nvim_get_current_buf()
  if previewable.is(current) then
    return current
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    local buf = api.nvim_win_get_buf(win)
    if api.nvim_win_get_config(win).relative == "" and previewable.is(buf) then
      return buf
    end
  end
  return nil
end

---@param room string
---@param doc string
---@return nil
local function clear(room, doc)
  local live_push = require("mdview.bindings.autocmds.live_push")
  local ws_client = require("mdview.adapter.ws_client")
  -- First, or a translation on its way would put the old text back.
  require("mdview.core.display").forget_room(room)
  ws_client.send_content(room, { M.TEXT }, { full = true })
  if require("mdview.helper.image_file").is_file(doc) then
    ws_client.send_doc(room, vim.fs.joinpath(vim.fs.dirname(doc), M.NAME))
  end
  live_push.forget_room(room)
  require("mdview.core.session").buffers[doc] = nil
  told[room] = doc
end

--- Bring every room right whose document is closed.
---@param again boolean|nil also those that were told before ("Sync": the page may have missed it)
---@return nil
function M.sweep(again)
  local state = require("mdview.core.state")
  if not state.get_server() or require("mdview.config").defaults.open_preview_tab then
    return
  end
  local live_push = require("mdview.bindings.autocmds.live_push")
  local generated = require("mdview.core.generated")
  local side_tabs = require("mdview.core.side_tabs")
  local open = open_documents()
  ---@type table<string, string>
  local closed = again and vim.deepcopy(told) or {}
  for _, room in ipairs(live_push.rooms()) do
    local doc = live_push.shown_document(room)
    if doc and not open[doc] and not generated.by_name(doc) and not side_tabs.is_side(room) then
      closed[room] = doc
    end
  end
  if next(closed) == nil then
    return
  end

  local pin = require("mdview.core.pin")
  local pinned = pin.get()
  local released = pinned ~= nil and not open[pinned] and not generated.by_name(pinned)
  if pinned and released then
    pin.clear()
    notify(
      ("[mdview] %s was closed: the preview is not pinned any more"):format(vim.fs.basename(pinned)),
      vim.log.levels.INFO
    )
  end

  local main = state.get_preview_key()
  local behavior = require("mdview.config.browser").defaults.behavior or "reuse"
  if behavior == "reuse" and main and closed[main] and not pin.is_pinned() then
    local buffer_switch = require("mdview.bindings.autocmds.buffer_switch")
    local buf = in_front()
    -- Entered already: its push is on the way (a display transform takes a while).
    -- Not so under a pin, which held it back.
    local on_its_way = buf ~= nil and not again and not released and buffer_switch._last == doc_of(buf)
    if buf and (on_its_way or buffer_switch.resync(buf)) then
      closed[main] = nil
      for _, follower in ipairs(require("mdview.core.lang_rooms").followers(main)) do
        closed[follower] = nil
      end
    end
  end
  for room, doc in pairs(closed) do
    clear(room, doc)
  end
end

local queued = false

---@param group integer
---@return nil
function M.attach(group)
  M.reset()
  require("lib.nvim.bindings.autocmd").create({ "BufDelete", "BufWipeout" }, function(ev)
    -- At once: opened again before the sweep below, the file is entered as news.
    local doc = doc_of(ev.buf)
    if not doc then
      return -- the scratch buffers of other plugins come and go
    end
    local buffer_switch = require("mdview.bindings.autocmds.buffer_switch")
    if buffer_switch._last == doc then
      buffer_switch._last = nil
    end
    if queued then
      return
    end
    queued = true
    -- The buffer is still there during the event, and what takes its place is not.
    vim.schedule(function()
      queued = false
      M.sweep()
    end)
  end, {
    group = group,
    desc = "[mdview] Take a closed document off the browser preview",
  })
end

return M
