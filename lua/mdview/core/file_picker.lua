---@module 'mdview.core.file_picker'
-- The file explorer of the preview ("Open…" of the buffer bar, the explorer
-- and case icons of the group bar): pick a file under a folder and open it in
-- Neovim.
--
--   "mdview-tab:files"           the tab asks for the files of Neovim's cwd;
--                                Neovim answers its room with the control
--                                field `files`:
--                                { cwd = "~/notes", list = { "a.md", "sub/b.md" },
--                                  truncated = false }
--   "mdview-tab:files:case"      the same for browser.case_dir (the case icon)
--   "mdview-tab:files:dir:<dir>" the same for the folder typed into the
--                                explorer (percent-encoded; `~` and $VARS
--                                expanded, a relative one is taken from the
--                                folder shown last)
--   "mdview-tab:open:<path>"     open <path> (relative to that folder,
--                                `/`-separated, percent-encoded) in the
--                                current window
--   "mdview-tab:open:<path>:<where>"  the same somewhere else: "tab" (a new
--                                tabpage), "split" (a split of the current
--                                window) or "buffer" (:badd, listed in the
--                                bars, nothing switches)
--
-- Only what Neovim offered can be opened: <path> must be in the list last sent
-- to that room, and after symlinks are resolved it must still lie under the
-- listed folder. The browser can ask for the names in a folder, but it never
-- opens a file that was not in such a list.

local api = vim.api

local M = {}

--- At most this many files go into one list.
M.MAX_FILES = 2000
--- At most this many directory entries are looked at (a home directory as cwd).
M.MAX_SCANNED = 20000
--- How deep the walk goes below the cwd.
M.MAX_DEPTH = 8
--- Directories never walked into, besides the hidden ones.
M.SKIP_DIRS = { node_modules = true, target = true, dist = true, __pycache__ = true }

--- The list last offered to each room: the cwd it was made in and its paths.
---@type table<string, { cwd: string, paths: table<string, true> }>
local offered = {}

local is_windows = vim.fn.has("win32") == 1

---@param path string
---@return string
local function norm(path)
  local p = vim.fs.normalize(path)
  return is_windows and p:lower() or p
end

--- The files under `cwd`, `/`-separated and relative to it, sorted without
--- regard to case; hidden entries and M.SKIP_DIRS are left out.
---@param cwd string
---@return string[] list
---@return boolean truncated
function M.list(cwd)
  local out, scanned, truncated = {}, 0, false
  local ok = pcall(function()
    for name, kind in
      vim.fs.dir(cwd, {
        depth = M.MAX_DEPTH,
        skip = function(dir)
          local base = vim.fs.basename(dir)
          return base:sub(1, 1) ~= "." and not M.SKIP_DIRS[base]
        end,
      })
    do
      scanned = scanned + 1
      if scanned > M.MAX_SCANNED or #out >= M.MAX_FILES then
        truncated = true
        break
      end
      local base = vim.fs.basename(name)
      if (kind == "file" or kind == "link") and base:sub(1, 1) ~= "." then
        out[#out + 1] = name
      end
    end
  end)
  if not ok then
    truncated = true
  end
  table.sort(out, function(a, b)
    local la, lb = a:lower(), b:lower()
    if la == lb then
      return a < b
    end
    return la < lb
  end)
  return out, truncated
end

--- Send the files under `root` (default: Neovim's cwd) to the preview watching
--- `room`, and remember them.
---@param room string
---@param root string|nil
---@return boolean sent
function M.send(room, root)
  local cwd = root or vim.fn.getcwd()
  local list, truncated = M.list(cwd)
  local paths = {}
  for _, p in ipairs(list) do
    paths[p] = true
  end
  offered[room] = { cwd = cwd, paths = paths }
  return require("mdview.adapter.control").send({
    files = { cwd = vim.fn.fnamemodify(cwd, ":~"), list = list, truncated = truncated },
  }, room)
end

--- The folder `dir` names as an absolute path: `~` and $VARS expanded, a
--- relative one taken from `base`; nil and why when it is no folder.
---@param dir string
---@param base string
---@return string|nil path
---@return string|nil why
function M.folder(dir, base)
  if dir == "" then
    return nil, "no folder given"
  end
  local path = vim.fs.normalize(dir)
  local absolute = path:sub(1, 1) == "/" or path:match("^%a:") ~= nil
  if not absolute then
    path = vim.fs.joinpath(base, path)
  end
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  if #path > 1 and not path:match("^%a:/$") then
    path = path:gsub("/$", "")
  end
  if vim.fn.isdirectory(path) ~= 1 then
    return nil, "not a folder"
  end
  return path
end

--- The configured case folder (browser.case_dir), or nil when none is set.
---@return string|nil
function M.case_dir()
  local dir = require("mdview.config.browser").defaults.case_dir
  if type(dir) ~= "string" or dir == "" then
    return nil
  end
  return dir
end

--- The case folder as the group bar names it: `~` and $VARS expanded, the
--- home directory shown as `~`; false when none is set.
---@return string|false
function M.case_label()
  local dir = M.case_dir()
  if not dir then
    return false
  end
  local path = vim.fs.normalize(dir)
  if not (path:sub(1, 1) == "/" or path:match("^%a:")) then
    path = vim.fs.joinpath(vim.fn.getcwd(), path)
  end
  return (vim.fn.fnamemodify(vim.fs.normalize(path), ":~"):gsub("\\", "/"))
end

--- Answer "mdview-tab:files…" (`arg` is what follows "mdview-tab:") for `room`.
---@param room string
---@param arg string "files", "files:case" or "files:dir:<encoded>"
---@return nil
function M.request(room, arg)
  local function tell(message)
    pcall(require("mdview.adapter.control").send, { notice = message, noticeKind = "error" }, room)
  end
  if arg == "files" then
    M.send(room)
    return
  end
  local dir, label
  -- A typed-in folder is taken from the folder shown; the case folder from
  -- the cwd, so the icon always opens the same one.
  local base = offered[room] and offered[room].cwd or vim.fn.getcwd()
  if arg == "files:case" then
    dir = M.case_dir()
    if not dir then
      tell("No case folder: set browser.case_dir")
      return
    end
    label = dir
    base = vim.fn.getcwd()
  elseif arg:sub(1, 10) == "files:dir:" then
    dir = M.decode(arg:sub(11))
    if not dir then
      tell("Not listed: a malformed folder name")
      return
    end
    label = dir
  else
    return
  end
  local path, why = M.folder(dir, base)
  if not path then
    tell("Not listed: " .. label .. ": " .. why)
    return
  end
  M.send(room, path)
end

--- `%xx` back to bytes (what the tab's encodeURIComponent made); nil when malformed.
---@param s string
---@return string|nil
function M.decode(s)
  if s:find("%%[^%x]") or s:find("%%%x?$") then
    return nil
  end
  return (s:gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

--- The absolute path `rel` names, if it was offered to `room` and lies under
--- that list's cwd once symlinks are resolved; else nil and why.
---@param room string
---@param rel string
---@return string|nil path
---@return string|nil why
function M.resolve(room, rel)
  local list = offered[room]
  if not list or not list.paths[rel] then
    return nil, "not in the list Neovim sent"
  end
  local root = vim.uv.fs_realpath(list.cwd)
  local real = vim.uv.fs_realpath(vim.fs.joinpath(list.cwd, rel))
  if not root or not real then
    return nil, "no longer there"
  end
  local r, p = norm(root), norm(real)
  if p ~= r and p:sub(1, #r + 1) ~= r:gsub("/$", "") .. "/" then
    return nil, "outside " .. vim.fn.fnamemodify(list.cwd, ":~")
  end
  local stat = vim.uv.fs_stat(real)
  if not stat or stat.type ~= "file" then
    return nil, "not a file"
  end
  return vim.fs.joinpath(list.cwd, rel)
end

--- Where a file can be opened besides the current window: the command that does it.
---@type table<string, fun(path: string)>
M.WHERE = {
  tab = function(path)
    vim.cmd.tabedit(path)
  end,
  split = function(path)
    vim.cmd.split(path)
  end,
  buffer = function(path)
    vim.cmd.badd(path)
  end,
}

--- Open `encoded` (from "mdview-tab:open:<encoded>[:<where>]") for the preview watching `room`.
---@param room string
---@param encoded string
---@return nil
function M.open(room, encoded)
  local original = encoded
  local control = require("mdview.adapter.control")
  local function tell(message, kind)
    pcall(control.send, { notice = message, noticeKind = kind or "error" }, room)
  end
  -- A trailing ":<where>" only counts for a known place; the path itself has
  -- no raw ":" (the tab percent-encodes it).
  local where
  local head, tail = encoded:match("^(.*):(%a+)$")
  if head and M.WHERE[tail] then
    encoded, where = head, tail
  end
  local rel = M.decode(encoded)
  local path, why
  if rel then
    path, why = M.resolve(room, rel)
  else
    why = "a malformed name"
  end
  if not path then
    tell("Not opened: " .. (rel or encoded) .. ": " .. why)
    return
  end
  local mode = api.nvim_get_mode()
  if mode.blocking or mode.mode:sub(1, 1) ~= "n" then
    require("mdview.core.busy").notice(room, mode.mode, "open it once Neovim is back in Normal mode", function()
      M.open(room, original)
    end)
    return
  end
  -- Not from a window that cannot show it (a file tree, E1513): tab and buffer
  -- do not depend on the current window.
  if where ~= "tab" and where ~= "buffer" then
    pcall(require("mdview.core.target_win").focus)
  end
  local ok, err
  if where then
    ok, err = pcall(M.WHERE[where], vim.fn.fnameescape(path))
  else
    ok, err = pcall(vim.cmd.edit, vim.fn.fnameescape(path))
  end
  if not ok then
    tell("Not opened: " .. rel .. ": " .. tostring(err):gsub("^Vim:", ""))
  end
end

---@private For tests: forget what was offered.
function M._reset()
  offered = {}
end

return M
