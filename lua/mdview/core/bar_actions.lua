---@module 'mdview.core.bar_actions'
--- The entries of the right-click menu in the preview's buffer bar, group bar
--- and file dialog (render/barMenu), sent over /nav as
---
---   "mdview-tab:do:<action>:<buf>:<tab>[:<new name>]"   for a buffer
---   "mdview-tab:do:<action>:file:<path>"                for a file of the dialog
---
--- <tab> is the group bar's row the entry is in, 0 for the buffer bar. <path>
--- and <new name> are percent-encoded. Copying goes to the `+` and unnamed
--- registers, as ui.nvim's tabline menu does it; the preview gets a message.

local api = vim.api
local uv = vim.uv or vim.loop

local M = {}

--- What a copy entry copies, of an absolute path.
local PARTS = {
  ["copy-abs"] = ":p",
  ["copy-rel"] = ":.",
  ["copy-name"] = ":t",
}

---@param room string
---@param message string
---@param kind "ok"|"warn"|"error"
local function tell(room, message, kind)
  pcall(require("mdview.adapter.control").send, { notice = message, noticeKind = kind }, room)
end

---@param room string
---@param path string
---@param part string
local function copy(room, path, part)
  local text = vim.fn.fnamemodify(path, part)
  pcall(vim.fn.setreg, "+", text)
  pcall(vim.fn.setreg, '"', text)
  tell(room, "Copied: " .. text, "ok")
end

---@param buf integer
---@return boolean
local function listed(buf)
  return api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted
end

--- The buffers of the row an entry was in, in the order the preview shows.
---@param tab integer|nil
---@return integer[]
local function row_of(tab)
  local tab_bar = require("mdview.core.tab_bar")
  if tab then
    return tab_bar.buffers_of(tab)
  end
  local out = {}
  for _, entry in ipairs(tab_bar.buffer_list() or {}) do
    out[#out + 1] = entry.id
  end
  return out
end

--- The buffers `action` closes: the others of the row, those left or right of
--- `buf`, or the saved ones (all but `buf`).
---@param action string
---@param row integer[]
---@param buf integer
---@return integer[]
function M.to_close(action, row, buf)
  local at
  for i, b in ipairs(row) do
    if b == buf then
      at = i
    end
  end
  local out = {}
  if not at then
    return out
  end
  for i, b in ipairs(row) do
    local hit = (action == "close-others" and i ~= at)
      or (action == "close-left" and i < at)
      or (action == "close-right" and i > at)
      or (action == "close-saved" and i ~= at and not vim.bo[b].modified)
    if hit then
      out[#out + 1] = b
    end
  end
  return out
end

---@param room string
---@param action string
---@param buf integer
---@param tab integer|nil
local function close_many(room, action, buf, tab)
  local tab_bar = require("mdview.core.tab_bar")
  local targets = M.to_close(action, row_of(tab), buf)
  local closed, kept = 0, 0
  for _, b in ipairs(targets) do
    if vim.bo[b].modified then
      kept = kept + 1
    elseif tab_bar.close_buffer(room, b, false, true) then
      closed = closed + 1
    end
  end
  local message = ("%d closed"):format(closed)
  if kept > 0 then
    message = message .. (", %d with unsaved changes kept"):format(kept)
  end
  tell(room, message, kept > 0 and "warn" or "ok")
  tab_bar.push(room)
end

--- Order the row by file name. Each buffer is moved to the end in turn, so the
--- tabline order (`vim.t.bufs`) follows.
---@param buf_row integer[]
---@param tab integer|nil
local function sort_by_name(buf_row, tab)
  local tab_bar = require("mdview.core.tab_bar")
  local keyed = {}
  for _, b in ipairs(buf_row) do
    local name = api.nvim_buf_get_name(b)
    keyed[#keyed + 1] = { buf = b, key = vim.fn.fnamemodify(name, ":t"):lower(), full = name }
  end
  table.sort(keyed, function(x, y)
    if x.key == y.key then
      return x.full < y.full
    end
    return x.key < y.key
  end)
  for _, entry in ipairs(keyed) do
    tab_bar.move(entry.buf, nil, tab)
  end
end

--- Whether `name` is a file name of its own: no folder, no control characters.
---@param name string|nil
---@return boolean
function M.valid_name(name)
  return type(name) == "string"
    and #name > 0
    and #name <= 255
    and name ~= "."
    and name ~= ".."
    and not name:find('[/\\:*?"<>|%c]')
end

--- Rename the file of `buf` to `name`, in its folder. Only a saved file buffer,
--- and never over an existing file.
---@param room string
---@param buf integer
---@param name string|nil
local function rename(room, buf, name)
  if not M.valid_name(name) then
    tell(room, "Not renamed: not a file name", "error")
    return
  end
  local old = api.nvim_buf_get_name(buf)
  local was = old ~= "" and uv.fs_stat(old) or nil
  if not was or vim.bo[buf].buftype ~= "" then
    tell(room, "Not renamed: this buffer has no file", "error")
    return
  end
  if vim.bo[buf].modified then
    tell(room, "Not renamed: it has unsaved changes, save it first", "warn")
    return
  end
  local new = vim.fn.fnamemodify(old, ":h") .. "/" .. name
  local taken = uv.fs_stat(new)
  -- A change of case on a file system that ignores it finds the file itself:
  -- the same file, not one that would be overwritten.
  if taken and not (taken.ino ~= 0 and taken.ino == was.ino and taken.dev == was.dev) then
    tell(room, "Not renamed: " .. name .. " exists", "error")
    return
  end
  local ok, err = uv.fs_rename(old, new)
  if not ok then
    tell(room, "Not renamed: " .. tostring(err), "error")
    return
  end
  local set, why = pcall(function()
    api.nvim_buf_set_name(buf, new)
    api.nvim_buf_call(buf, function()
      vim.cmd("silent! edit!")
    end)
  end)
  if not set then
    tell(room, "Renamed, but the buffer kept its old name: " .. tostring(why), "warn")
  else
    tell(room, "Renamed to " .. name, "ok")
  end
end

---@param room string
---@param action string
---@param encoded string
local function file_entry(room, action, encoded)
  if not PARTS[action] then
    return
  end
  local picker = require("mdview.core.file_picker")
  local rel = picker.decode(encoded)
  local path, why
  if rel then
    path, why = picker.resolve(room, rel)
  end
  if not path then
    tell(room, "Not copied: " .. (why or "a malformed name"), "error")
    return
  end
  copy(room, path, PARTS[action])
end

--- Act on an entry; `arg` is what follows "mdview-tab:do:".
---@param room string
---@param arg string
---@return nil
function M.handle(room, arg)
  local file_action, encoded = arg:match("^([%a%-]+):file:(.+)$")
  if file_action then
    file_entry(room, file_action, encoded)
    return
  end
  local action, b, t, rest = arg:match("^([%a%-]+):(%d+):(%d+):?(.*)$")
  local buf, tab = tonumber(b), tonumber(t)
  if not action or #b > 9 or #t > 9 or not listed(buf) then
    -- Closed since the list was sent: show the lists as they are now.
    require("mdview.core.tab_bar").push(room)
    return
  end
  if tab == 0 or not api.nvim_tabpage_is_valid(tab) then
    tab = nil
  end
  if PARTS[action] then
    local path = api.nvim_buf_get_name(buf)
    if path == "" then
      tell(room, "Not copied: this buffer has no file", "warn")
    else
      copy(room, path, PARTS[action])
    end
    return
  end
  local mode = api.nvim_get_mode()
  if mode.blocking or mode.mode:sub(1, 1) ~= "n" then
    require("mdview.core.busy").notice(room, mode.mode, "do it once Neovim is back in Normal mode", function()
      M.handle(room, arg)
    end)
    return
  end
  if action == "save" then
    local ok, err = pcall(api.nvim_buf_call, buf, function()
      vim.cmd("silent update")
    end)
    tell(room, ok and "Saved" or ("Not saved: " .. tostring(err)), ok and "ok" or "error")
  elseif action == "rename" then
    rename(room, buf, require("mdview.core.file_picker").decode(rest))
  elseif action == "sort-name" then
    sort_by_name(row_of(tab), tab)
  elseif action:sub(1, 6) == "close-" then
    close_many(room, action, buf, tab)
  end
  require("mdview.core.tab_bar").push(room)
end

return M
