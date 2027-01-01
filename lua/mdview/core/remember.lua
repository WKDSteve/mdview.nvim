---@module 'mdview.core.remember'
-- What was changed in the page, kept for the next Neovim.
--
-- Only options setup() does not name are kept: what setup() names holds at
-- every start, and a change of it ends with the session. One small JSON file
-- (`M.path`) with the values by config path. It is read at `:MDView start`, and
-- only what `allowed` still takes counts, so a file that was edited or is from
-- another version can set nothing the page could not.

local M = {}

---@return string
function M.path()
  return vim.fs.joinpath(vim.fn.stdpath("data"), "mdview", "settings.json")
end

---@return table<string, any>
function M.read()
  local file = io.open(M.path(), "r")
  if not file then
    return {}
  end
  local text = file:read("*a")
  file:close()
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  return ok and type(data) == "table" and not vim.islist(data) and data or {}
end

---@param data table<string, any>
---@return boolean
local function save(data)
  local path = M.path()
  if next(data) == nil then
    os.remove(path)
    return true
  end
  local ok, json = pcall(vim.json.encode, data)
  if not ok or not pcall(vim.fn.mkdir, vim.fs.dirname(path), "p") then
    return false
  end
  -- Another Neovim may read it at this moment: never a half-written file.
  local tmp = ("%s.%d"):format(path, vim.fn.getpid())
  local file = io.open(tmp, "w")
  if not file then
    return false
  end
  local written = file:write(json)
  file:close()
  if not written or not (vim.uv or vim.loop).fs_rename(tmp, path) then
    os.remove(tmp)
    return false
  end
  return true
end

--- Keep `value` for the option at `path`, or forget it (`nil`).
---@param path string
---@param value any
---@return boolean
function M.keep(path, value)
  local data = M.read()
  if vim.deep_equal(data[path], value) then
    return true
  end
  data[path] = value
  return save(data)
end

return M
