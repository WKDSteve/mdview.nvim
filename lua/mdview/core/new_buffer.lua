---@module 'mdview.core.new_buffer'
-- "Open in a new Neovim buffer" / "Open in a new Neovim tab" from the Copy
-- menu of the preview: the source lines of the selection (or the whole
-- document) go into a new buffer that Neovim shows in the current window, or
-- in a tab of its own.
--
-- The request comes over the existing /nav queue as
-- "mdview-newbuf:<first>:<last>:<doc>" (current window) or
-- "mdview-newtab:<first>:<last>:<doc>" (new tab): 1-based source lines (0:0
-- for the whole document) and the document the tab says it shows. The lines
-- are taken from the buffer, not from the rendered page: the new buffer holds
-- Markdown.
--
-- The buffer gets a name next to the source ("<stem>-copy.md", then
-- "-copy-2.md", ...) that is neither a file nor another buffer, so the preview
-- follows it like any document; it is not written until you write it.

local api = vim.api

local M = {}

--- A new buffer in the current window.
M.PREFIX = "mdview-newbuf:"
--- A new buffer in a tab of its own.
M.TAB_PREFIX = "mdview-newtab:"
--- At most this many lines go into a new buffer.
M.MAX_LINES = 100000

---@alias mdview.NewBufferWhere "window"|"tab"

--- Where a request wants the buffer, and the rest of it (nil: not such a request).
---@param href any
---@return mdview.NewBufferWhere|nil where
---@return string|nil rest
local function split(href)
  if type(href) ~= "string" then
    return nil
  end
  if href:sub(1, #M.PREFIX) == M.PREFIX then
    return "window", href:sub(#M.PREFIX + 1)
  end
  if href:sub(1, #M.TAB_PREFIX) == M.TAB_PREFIX then
    return "tab", href:sub(#M.TAB_PREFIX + 1)
  end
  return nil
end

--- Is `href` (from /nav) such a request?
---@param href any
---@return boolean
function M.is_request(href)
  return split(href) ~= nil
end

---@param s string
---@return integer|nil
local function line_of(s)
  return s:match("^%d+$") and #s <= 9 and tonumber(s) or nil
end

--- Parse a request: the line range (nil for the whole document), the
--- document, and where the buffer goes.
---@param href string
---@return {first: integer, last: integer}|false|nil range # false: the whole document; nil: not a valid request
---@return string|nil doc
---@return mdview.NewBufferWhere|nil where
function M.parse(href)
  local where, rest = split(href)
  if not where or not rest then
    return nil
  end
  local a, b, doc = rest:match("^(%d+):(%d+):(.*)$")
  local first, last = a and line_of(a), b and line_of(b)
  if not first or not last then
    return nil
  end
  if first == 0 and last == 0 then
    return false, doc, where
  end
  if first < 1 or last < first then
    return nil
  end
  return { first = first, last = last }, doc, where
end

--- Is `name` the name of a buffer? (`bufnr()` would take it as a pattern.)
---@param name string
---@return boolean
local function is_buffer(name)
  local normalize = require("mdview.helper.normalize")
  local want = normalize.path(vim.fn.fnamemodify(name, ":p"))
  for _, b in ipairs(api.nvim_list_bufs()) do
    if normalize.path(api.nvim_buf_get_name(b)) == want then
      return true
    end
  end
  return false
end

--- A name for the new buffer next to `source`: not a file, not a buffer.
---@param source string the source buffer's name ("" for none)
---@return string
function M.free_name(source)
  local dir, stem = vim.fn.getcwd(), "document"
  if source ~= "" and not source:match("^%a[%w+.-]+://") then
    dir = vim.fn.fnamemodify(source, ":p:h")
    stem = vim.fn.fnamemodify(source, ":t:r")
    if stem == "" then
      stem = "document"
    end
  end
  for n = 1, 999 do
    local name = ("%s/%s-copy%s.md"):format(dir, stem, n == 1 and "" or "-" .. n)
    if vim.fn.filereadable(name) == 0 and not is_buffer(name) then
      return name
    end
  end
  return ("%s/%s-copy-%d.md"):format(dir, stem, vim.uv.hrtime())
end

--- Open a new buffer with `lines`, named after `source`: in the current
--- window, or in a tab of its own.
---@param lines string[]
---@param source string
---@param where mdview.NewBufferWhere|nil default "window"
---@return integer buf
function M.open(lines, source, where)
  -- Ready before it is shown: the preview follows BufEnter, and an unnamed
  -- buffer without a filetype is nothing it shows.
  local buf = api.nvim_create_buf(true, false)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  api.nvim_buf_set_name(buf, M.free_name(source))
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].modified = true
  if where ~= "tab" then
    pcall(require("mdview.core.target_win").focus)
  end
  local ok, err = pcall(function()
    vim.cmd((where == "tab" and "tab sbuffer " or "buffer ") .. buf)
  end)
  if not ok then
    -- Not shown ('nohidden' and a modified buffer in the window, say): a
    -- buffer nobody sees would only be in the way.
    pcall(api.nvim_buf_delete, buf, { force = true })
    error(err, 0)
  end
  return buf
end

--- Tell the tab of `room`.
---@param room string
---@param message string
---@param kind string|nil "ok", "warn" or "error" (default)
local function tell(room, message, kind)
  pcall(require("mdview.adapter.control").send, { notice = message, noticeKind = kind or "error" }, room)
end

--- Act on a request from the tab watching `room`.
---@param room string
---@param href string
---@param source_buffer fun(room: string, doc: string|nil): integer|nil, string|nil the buffer the tab shows, or why there is none
---@return nil
function M.handle(room, href, source_buffer)
  local range, doc, where = M.parse(href)
  if range == nil then
    return
  end
  local buf, why = source_buffer(room, doc)
  if not buf then
    tell(room, "No new buffer: " .. (why or "the document is not loaded"))
    return
  end
  local mode = api.nvim_get_mode()
  if mode.blocking or mode.mode:sub(1, 1) ~= "n" then
    require("mdview.core.busy").notice(room, mode.mode, "try again once it is back in Normal mode", function()
      M.handle(room, href, source_buffer)
    end)
    return
  end
  local count = api.nvim_buf_line_count(buf)
  local first, last = 1, count
  if range then
    first, last = math.min(range.first, count), math.min(range.last, count)
  end
  if last - first + 1 > M.MAX_LINES then
    last = first + M.MAX_LINES - 1
  end
  local lines = api.nvim_buf_get_lines(buf, first - 1, last, false)
  local ok, result = pcall(M.open, lines, api.nvim_buf_get_name(buf), where)
  if not ok then
    tell(room, "No new buffer: " .. tostring(result))
    return
  end
  tell(
    room,
    ("Opened %s in Neovim (%d lines)"):format(vim.fn.fnamemodify(api.nvim_buf_get_name(result), ":t"), #lines),
    "ok"
  )
end

return M
