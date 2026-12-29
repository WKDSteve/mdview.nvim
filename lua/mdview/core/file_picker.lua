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
--                                and, when some of them are open as a listed
--                                buffer, right after it with `openFiles`:
--                                { cwd = "~/notes", open = {
--                                  { path = "a.md", id = 3, modified = false } } }
--                                That one is sent again whenever it changes
--                                (M.refresh). A control of its own: the names
--                                alone can come near the size the relay takes.
--                                The page closes such a file with the messages
--                                of the bars ("mdview-tab:close:<buf>",
--                                core/tab_bar).
--   "mdview-tab:files:case"      the same for browser.case_dir (the case icon)
--   "mdview-tab:files:doc"       the same for the folder of the document that
--                                the asking page shows; which one that is
--                                Neovim knows, the page names none
--   "mdview-tab:files:dir:<dir>" the same for the folder typed into the
--                                explorer (percent-encoded; `~` and $VARS
--                                expanded, a relative one is taken from the
--                                folder shown last)
--   "mdview-tab:open:<path>"     open <path> (relative to that folder,
--                                `/`-separated, percent-encoded) in the
--                                current window
--   "mdview-tab:open:<path>:<where>"  the same somewhere else: "tab" (a new
--                                tabpage), "split" (a split of the current
--                                window) or "buffer" (the current window, like
--                                no place at all)
--   "mdview-tab:open:<path>[:<where>]:bg"  the same in the background: the tab
--                                or split is made, but Neovim stays in the
--                                window it is in, and so does the preview;
--                                "buffer" or no place: `:badd` (listed in the
--                                bars, shown nowhere)
--
-- Every list says in `places` which folders the two buttons above it stand for
-- (mdview.FilePlaces); when that changes later, the control `filePlaces` does.
--
-- Only what Neovim offered can be opened: <path> must be in the list last sent
-- to that room, and after symlinks are resolved it must still lie under the
-- listed folder. The browser can ask for the names in a folder, but it never
-- opens a file that was not in such a list.

local api = vim.api

local M = {}

--- At most this many files go into one list.
M.MAX_FILES = 2000
--- At most this many of them are reported as open (as many as a bar shows).
M.MAX_OPEN = 200
--- At most this many directory entries are looked at (a home directory as cwd).
M.MAX_SCANNED = 20000
--- How deep the walk goes below the cwd.
M.MAX_DEPTH = 8
--- Directories never walked into, besides the hidden ones.
M.SKIP_DIRS = { node_modules = true, target = true, dist = true, __pycache__ = true }

---@class mdview.OpenFile
---@field path string a path of the list
---@field id integer the buffer
---@field modified boolean it has unsaved changes

---@class mdview.Offered
---@field cwd string the folder the list was made in
---@field paths table<string, true>
---@field links string[] those of the paths that are symlinks
---@field folded table<string, string[]> the paths by their spelling without case (Windows)
---@field real table<string, string[]>|nil the links by the file they lead to; made on first use
---@field rows table<string, string[]> the paths a buffer name stands for, once looked up
---@field open mdview.OpenFile[] what the room was told last
---@field places mdview.FilePlaces|nil what the room was told last

---@class mdview.FilePlaces
---@field cwd string Neovim's cwd, as a label
---@field doc string|false the folder of the document the room shows; false: none
---@field why string|nil why there is none
---@field cwdListed boolean the list is that of the cwd
---@field docListed boolean the list is that of the document's folder
---@field same boolean both are one folder

--- The list last offered to each room.
---@type table<string, mdview.Offered>
local offered = {}

local open_literal = require("lib.nvim.buffer.open_literal")

local is_windows = vim.fn.has("win32") == 1

---@param path string
---@return string
local function norm(path)
  local p = vim.fs.normalize(path)
  return is_windows and p:lower() or p
end

--- `vim.fs.dir` that reads `$NAME` and `~` in `path` as ordinary characters (lib.nvim);
--- an older lib.nvim has no such function, then it is `vim.fs.dir` itself.
---@param path string
---@param opts? table
---@return fun(): string?, string?
local function dir_entries(path, opts)
  local ok, literal = pcall(require, "lib.nvim.fs.literal")
  if ok and type(literal) == "table" and type(literal.dir) == "function" then
    return literal.dir(path, opts)
  end
  return vim.fs.dir(path, opts)
end

--- The files under `cwd`, `/`-separated and relative to it, sorted without
--- regard to case; hidden entries and M.SKIP_DIRS are left out.
---@param cwd string
---@return string[] list
---@return boolean truncated
---@return string[] links the entries of `list` that are symlinks
function M.list(cwd)
  local out, scanned, truncated, links = {}, 0, false, {}
  local ok = pcall(function()
    for name, kind in
      dir_entries(cwd, {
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
        if kind == "link" then
          links[#links + 1] = name
        end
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
  return out, truncated, links
end

--- `path` below `root` (both absolute), or nil when it is not.
---@param root string
---@param path string
---@return string|nil
local function below(root, path)
  -- Real names: a "$" in one is no variable.
  local as_is = { expand_env = false }
  local r, p = vim.fs.normalize(root, as_is):gsub("/$", "") .. "/", vim.fs.normalize(path, as_is)
  local head = p:sub(1, #r)
  if #p > #r and (head == r or (is_windows and head:lower() == r:lower())) then
    return p:sub(#r + 1)
  end
  return nil
end

--- The paths of `list` that are the file `name` (a buffer name): spelled that
--- way, or (Windows) in another case, or reached through symlinks on either
--- side. Usually one; a file and a link to it are one buffer in Neovim.
---@param list mdview.Offered
---@param name string
---@return string[]
local function rows_of(list, name)
  if list.rows[name] then
    return list.rows[name]
  end
  local out, have = {}, {}
  local function add(path)
    if not have[path] then
      have[path] = true
      out[#out + 1] = path
    end
  end
  local function look_up(rel)
    if not rel then
      return
    end
    if list.paths[rel] then
      add(rel)
    elseif is_windows then
      for _, path in ipairs(list.folded[rel:lower()] or {}) do
        add(path)
      end
    end
  end
  look_up(below(list.cwd, name))
  local real = vim.uv.fs_realpath(name)
  if real then
    look_up(below(vim.uv.fs_realpath(list.cwd) or list.cwd, real))
    if not list.real then
      list.real = {}
      for _, link in ipairs(list.links) do
        local target = vim.uv.fs_realpath(vim.fs.joinpath(list.cwd, link))
        if target then
          local key = norm(target)
          list.real[key] = list.real[key] or {}
          table.insert(list.real[key], link)
        end
      end
    end
    for _, link in ipairs(list.real[norm(real)] or {}) do
      add(link)
    end
  end
  list.rows[name] = out
  return out
end

--- The files of `list` that are open as a listed buffer, by buffer number.
---@param list mdview.Offered
---@return mdview.OpenFile[]
local function open_files(list)
  local out = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if vim.bo[buf].buflisted and vim.bo[buf].buftype == "" then
      local name = api.nvim_buf_get_name(buf)
      if name ~= "" then
        for _, path in ipairs(rows_of(list, name)) do
          if #out >= M.MAX_OPEN then
            return out
          end
          out[#out + 1] = {
            path = path,
            id = buf,
            modified = vim.bo[buf].modified == true,
            group = require("mdview.core.buffer_groups").entry(buf),
          }
        end
      end
    end
  end
  return out
end

--- Tell `room` which files of its list are open.
---@param room string
---@return nil
local function send_open(room)
  local list = offered[room]
  if list then
    require("mdview.adapter.control").send({
      openFiles = { cwd = vim.fn.fnamemodify(list.cwd, ":~"), open = list.open },
    }, room)
  end
end

--- The folder of the document `room` shows, or nil and why there is none.
---@param room string
---@return string|nil dir
---@return string|nil why
function M.doc_dir(room)
  local doc = require("mdview.bindings.autocmds.live_push").shown_document(room)
  if not doc then
    return nil, "No document is open"
  end
  if require("mdview.core.generated").by_name(doc) then
    return nil, "The document is no file"
  end
  local dir = vim.fs.dirname(doc)
  if vim.fn.isdirectory(dir) ~= 1 then
    return nil, "Its folder does not exist"
  end
  return dir
end

--- What the two buttons of the dialog in `room` stand for, while it shows `list`.
---@param room string
---@param list mdview.Offered
---@return mdview.FilePlaces
local function places_of(room, list)
  local function real(path)
    return norm(vim.uv.fs_realpath(path) or path)
  end
  local function label(path)
    local text = vim.fn.fnamemodify(path, ":~")
    return is_windows and (text:gsub("\\", "/")) or text
  end
  local cwd = vim.fn.getcwd()
  local doc, why = M.doc_dir(room)
  local shown, real_cwd, real_doc = real(list.cwd), real(cwd), doc and real(doc)
  return {
    cwd = label(cwd),
    doc = doc and label(doc) or false,
    why = why,
    cwdListed = shown == real_cwd,
    docListed = shown == real_doc,
    same = real_cwd == real_doc,
  }
end

--- Tell `room` what the two buttons stand for, if it got a list and that changed.
--- `live_push` calls it when the room shows another document.
---@param room string
---@return nil
function M.refresh_places(room)
  local list = offered[room]
  if not list then
    return
  end
  local places = places_of(room, list)
  if not vim.deep_equal(places, list.places) then
    list.places = places
    require("mdview.adapter.control").send({ filePlaces = places }, room)
  end
end

--- Send the files under `root` (default: Neovim's cwd) to the preview watching
--- `room`, and remember them.
---@param room string
---@param root string|nil
---@return boolean sent
function M.send(room, root)
  local cwd = root or vim.fn.getcwd()
  local list, truncated, links = M.list(cwd)
  local paths, folded = {}, {}
  for _, p in ipairs(list) do
    paths[p] = true
    if is_windows then
      local key = p:lower()
      folded[key] = folded[key] or {}
      table.insert(folded[key], p)
    end
  end
  ---@type mdview.Offered
  local offer = { cwd = cwd, paths = paths, links = links, folded = folded, rows = {}, open = {} }
  offer.open = open_files(offer)
  offer.places = places_of(room, offer)
  offered[room] = offer
  local sent = require("mdview.adapter.control").send({
    files = { cwd = vim.fn.fnamemodify(cwd, ":~"), list = list, truncated = truncated, places = offer.places },
  }, room)
  if #offer.open > 0 then
    send_open(room)
  end
  return sent
end

--- Tell the previews that got a list which of its files are open now, if that
--- changed; core/tab_bar calls it whenever it sends the lists of the bars.
--- Only the open files are sent, not the names again. The cwd may be another one
--- too (`M.refresh_places`).
---@param room string|nil only this room, changed or not; nil: every room
---@return nil
function M.refresh(room)
  local rooms = {}
  for key, list in pairs(offered) do
    if room == nil or room == key then
      M.refresh_places(key)
      local open = open_files(list)
      if room or not vim.deep_equal(open, list.open) then
        list.open = open
        rooms[#rooms + 1] = key
      end
    end
  end
  if #rooms <= 1 then
    if rooms[1] then
      send_open(rooms[1])
    end
    return
  end
  -- A tab per document: only those that still have one (as control.broadcast).
  require("mdview.adapter.ws_client").tab_rooms(function(tabs)
    for _, key in ipairs(rooms) do
      if not tabs or vim.tbl_contains(tabs, key) then
        send_open(key)
      end
    end
  end)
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
---@param arg string "files", "files:case", "files:doc" or "files:dir:<encoded>"
---@return nil
function M.request(room, arg)
  local function tell(message)
    pcall(require("mdview.adapter.control").send, { notice = message, noticeKind = "error" }, room)
  end
  if arg == "files" then
    M.send(room)
    return
  end
  if arg == "files:doc" then
    local doc, reason = M.doc_dir(room)
    if doc then
      M.send(room, doc)
    else
      tell("Not listed: " .. reason)
    end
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
  -- The root of a drive ("C:/") has its "/" already.
  local inside = norm(root):gsub("/$", "") .. "/"
  if norm(real):sub(1, #inside) ~= inside then
    return nil, "outside " .. vim.fn.fnamemodify(list.cwd, ":~")
  end
  local stat = vim.uv.fs_stat(real)
  if not stat or stat.type ~= "file" then
    return nil, "not a file"
  end
  return vim.fs.joinpath(list.cwd, rel)
end

--- Where a file can be opened: the command that shows it there and makes that
--- window the current one, so the preview follows through BufEnter.
---@type table<string, fun(path: string)>
M.WHERE = {
  tab = function(path)
    open_literal(path, { cmd = "tabedit" })
  end,
  split = function(path)
    open_literal(path, { cmd = "split" })
  end,
  buffer = function(path)
    open_literal(path)
  end,
}

--- The last part of a request for a file in the background.
M.BACKGROUND = "bg"

--- The events of going to another window, tabpage or buffer.
local ENTER_EVENTS = "BufEnter,BufLeave,WinEnter,WinLeave,TabEnter,TabLeave"

--- Run `fn`, which may go to other windows and tabpages, and come back to the
--- current window. Nobody switched, so nobody is told: without the events of
--- ENTER_EVENTS the preview (and whatever else follows the current buffer) stays
--- where it is. What a new file or window needs (filetype, TabNew, BufWinEnter)
--- still fires.
---@param fn fun()
---@return boolean ok
---@return any err
local function in_background(fn)
  local win = api.nvim_get_current_win()
  local ignored = vim.o.eventignore
  vim.o.eventignore = ignored == "" and ENTER_EVENTS or (ignored .. "," .. ENTER_EVENTS)
  local ok, err = pcall(fn)
  if api.nvim_win_is_valid(win) then
    pcall(api.nvim_set_current_win, win)
  end
  vim.o.eventignore = ignored
  return ok, err
end

--- Take a request apart: the name and, after it, where to open the file and
--- whether in the background. Only known words count: the name itself has no
--- raw ":" (the tab percent-encodes it), so anything else is left in it and is
--- then a name nobody offered.
---@param request string "<encoded>[:<where>][:bg]"
---@return string encoded
---@return string|nil where a key of M.WHERE
---@return boolean background
local function parse(request)
  local background = false
  local head, tail = request:match("^(.*):(%a+)$")
  if head and tail == M.BACKGROUND then
    request, background = head, true
    head, tail = request:match("^(.*):(%a+)$")
  end
  if head and M.WHERE[tail] then
    return head, tail, background
  end
  return request, nil, background
end

--- Open `encoded` (from "mdview-tab:open:<encoded>[:<where>][:bg]") for the preview watching `room`.
---@param room string
---@param encoded string
---@return nil
function M.open(room, encoded)
  local original = encoded
  local control = require("mdview.adapter.control")
  local function tell(message, kind)
    pcall(control.send, { notice = message, noticeKind = kind or "error" }, room)
  end
  local where, background
  encoded, where, background = parse(encoded)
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
  local function show()
    -- Not from a window that cannot show it (a file tree, E1513): only a tab
    -- does not depend on the current window.
    if where ~= "tab" then
      pcall(require("mdview.core.target_win").focus)
    end
    M.WHERE[where or "buffer"](path)
  end
  local ok, err
  if not background then
    ok, err = pcall(show)
  elseif where == "tab" or where == "split" then
    ok, err = in_background(show)
  else
    ok, err = pcall(open_literal, path, { cmd = "badd" })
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
