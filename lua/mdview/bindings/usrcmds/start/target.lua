---@module 'mdview.bindings.usrcmds.start.target'
--- The file argument of :MDView start: which file is meant, and the buffer that
--- stands for it. The file is loaded into a buffer without a window, so the
--- preview treats it like any other document (live text, write-backs) while the
--- window layout stays as it is.

local expand_path = require("lib.nvim.cross.fs.expand_path")
local mirror = require("mdview.core.mirror")
local previewable = require("mdview.helper.previewable")

local api = vim.api
local uv = vim.uv or vim.loop

local M = {}

--- The spellings `words` can stand for, the most literal first: a file may be
--- called `$x.md`, so a name is only expanded when no file has it as typed.
---@param words string[] # the words of the command line that are no `cwd=`/`port=`
---@return string[] names
local function spellings(words)
  local out = {}
  local function add(name)
    if name ~= "" and not vim.tbl_contains(out, name) then
      out[#out + 1] = name
    end
  end
  local whole = table.concat(words, " ")
  -- `"my notes.md"` and `my notes.md`: the command line is split at blanks.
  for _, name in ipairs({ whole, whole:match('^"(.*)"$') or whole:match("^'(.*)'$") or "", words[1] }) do
    add(name)
    add((name:gsub("\\([%$#%%~])", "%1")))
    add(expand_path(name))
  end
  return out
end

--- The file the user means: one on disk, or a buffer that has no file yet.
---@param words string[]
---@return string|nil abs, string|nil err
local function find(words)
  local folder
  for _, name in ipairs(spellings(words)) do
    local abs = vim.fn.fnamemodify(name, ":p")
    local stat = uv.fs_stat(abs)
    if stat and stat.type == "directory" then
      folder = folder or abs
    elseif stat then
      if not uv.fs_access(abs, "R") then
        return nil, "cannot read " .. abs
      end
      return abs, nil
    elseif mirror.loaded_buffer_of(abs) then
      return abs, nil
    end
  end
  if folder then
    return nil, "not a file: " .. folder
  end
  return nil, "no such file: " .. vim.fn.fnamemodify(table.concat(words, " "), ":p")
end

--- The loaded buffer of the file `words` names.
---@param words string[]
---@return integer|nil bufnr, string|nil err
function M.buffer(words)
  local view = require("mdview.core.generated").by_name(words[1])
  if view then
    return view, nil
  end
  local abs, err = find(words)
  if not abs then
    return nil, err
  end
  local buf = mirror.loaded_buffer_of(abs)
  local known = buf ~= nil
  if not buf then
    local before = {}
    for _, b in ipairs(api.nvim_list_bufs()) do
      before[b] = true
    end
    buf = vim.fn.bufadd(abs)
    known = before[buf] == true
    local ok, load_err = pcall(vim.fn.bufload, buf)
    if not ok then
      if not known then
        pcall(api.nvim_buf_delete, buf, { force = true })
      end
      return nil, ("cannot open %s: %s"):format(abs, tostring(load_err))
    end
  end
  if vim.bo[buf].filetype == "" then
    -- Filetype detection is off, or did not run for a buffer without a window.
    local ft = vim.filetype.match({ buf = buf, filename = abs })
    if ft then
      vim.bo[buf].filetype = ft
    end
  end
  if not previewable.is(buf) then
    if not known then
      pcall(api.nvim_buf_delete, buf, { force = true })
    end
    return nil, "not a file mdview previews: " .. abs
  end
  if not known then
    -- As after `:badd`: a change from the preview must not sit in a buffer the
    -- user cannot see.
    vim.bo[buf].buflisted = true
  end
  return buf, nil
end

return M
