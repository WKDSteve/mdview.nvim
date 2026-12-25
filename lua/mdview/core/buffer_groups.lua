---@module 'mdview.core.buffer_groups'
-- Which open files belong together, shown in the bars of the preview as one
-- color strip on the buffer's button (and on the file dialog's row).
--
-- mdview does not decide what belongs together. Two things do:
--   * a provider: a plugin registers `fn(path) -> { key, label } | nil` with
--     `require("mdview").register_buffer_group(name, fn)`; it acts at once;
--   * `browser.buffer_colors` for everyone else (off by default): "project"
--     (one group per repository), a list of folders (each direct subfolder is
--     a group), or a function of the same shape as a provider.
-- A provider wins over the configuration; "off" switches both off.
--
-- `key` tells which group a file is in (same key, same color); `label` names
-- it, in the button's title and its accessible name, so color is never the
-- only sign. The colors are the numbers 1..PALETTE, handed out in the order
-- the groups appear and kept for as long as one of the group's buffers is
-- listed; the stylesheet turns a number into a color. With fewer than two
-- groups open nothing is sent: a single color tells nothing.
--
-- The group of a path is remembered: the bars are sent on every window
-- change, and a provider may touch the disk. A buffer with another name is
-- another path and is asked again.

local api = vim.api

local expand_path = require("lib.nvim.cross.fs.expand_path")
local normkey = require("lib.nvim.fs.normkey")
local notify = require("lib.nvim.notify").create("").notify

local M = {}

--- The number of colors the stylesheet has.
M.PALETTE = 8
--- The longest key and label that are taken.
M.MAX_TEXT = 120
--- The memo forgets everything past this many paths.
M.MAX_CACHE = 2000

---@class mdview.BufferGroup
---@field key string same key, same color
---@field label string what the group is called

---@class mdview.BufferGroupInfo
---@field label string
---@field color integer 1..PALETTE

---@alias mdview.BufferGroupFn fun(path: string): mdview.BufferGroup|nil

--- Providers in the order they were registered.
---@type { name: string, fn: mdview.BufferGroupFn }[]
local providers = {}
---@type table<string, boolean>
local warned = {}
--- path -> group (false: none)
---@type table<string, mdview.BufferGroup|false>
local cache = {}
local cache_n = 0
--- listed folder -> the names its files can have: as configured, and with links resolved.
---@type table<string, string[]>
local folder_names = {}
--- The configuration the memo was made for.
local cache_cfg = nil
--- key -> color number, for the keys listed now.
---@type table<string, integer>
local colors = {}
--- buffer -> info, from the last `snapshot`.
---@type table<integer, mdview.BufferGroupInfo>
local snap = {}

local function warn_once(id, message)
  if warned[id] then
    return
  end
  warned[id] = true
  notify(message, vim.log.levels.WARN)
end

---@return any
local function config()
  return require("mdview.config.browser").defaults.buffer_colors
end

---@return boolean
local function active()
  local cfg = config()
  if cfg == "off" then
    return false
  end
  return #providers > 0 or (cfg ~= nil and cfg ~= false)
end

--- Forget what was worked out (a provider's answers changed, say).
---@return nil
function M.invalidate()
  cache, cache_n = {}, 0
  folder_names = {}
end

--- Register provider `name`; one with the same name is replaced.
---@param name string
---@param fn mdview.BufferGroupFn
---@return boolean ok
function M.register(name, fn)
  if type(name) ~= "string" or name == "" or type(fn) ~= "function" then
    return false
  end
  M.unregister(name)
  providers[#providers + 1] = { name = name, fn = fn }
  warned["provider:" .. name] = nil
  M.invalidate()
  require("mdview.core.tab_bar").schedule()
  return true
end

---@param name string
---@return boolean removed
function M.unregister(name)
  for i, p in ipairs(providers) do
    if p.name == name then
      table.remove(providers, i)
      M.invalidate()
      require("mdview.core.tab_bar").schedule()
      return true
    end
  end
  return false
end

--- A well-formed answer or nil.
---@param value any
---@return mdview.BufferGroup|nil
local function clean(value)
  if type(value) ~= "table" then
    return nil
  end
  local key, label = value.key, value.label
  if type(key) ~= "string" or key == "" or #key > M.MAX_TEXT * 4 then
    return nil
  end
  if label ~= nil and type(label) ~= "string" then
    return nil
  end
  label = (label ~= nil and label ~= "") and label or key
  -- Invalid UTF-8 would fail the whole message to the relay, not just this
  -- label (vim.json.encode lets it through, vim.fn.json_encode does not).
  if not (pcall(vim.fn.json_encode, label) and pcall(vim.fn.json_encode, key)) then
    return nil
  end
  -- By characters: a cut inside one would make it invalid.
  return { key = key, label = vim.fn.strcharpart(label, 0, M.MAX_TEXT) }
end

--- Ask `fn`; an error or an answer of the wrong shape is no group, with one
--- warning per `id` (until the provider is registered again).
---@param id string
---@param what string
---@param fn function
---@param path string
---@return mdview.BufferGroup|nil
local function ask(id, what, fn, path)
  local ok, value = pcall(fn, path)
  if not ok then
    warn_once(id, ("[mdview] %s failed (%s); its buffers have no group color"):format(what, tostring(value)))
    return nil
  end
  if value == nil or value == false then
    return nil
  end
  local group = clean(value)
  if not group then
    warn_once(
      id,
      ("[mdview] %s returned something other than { key = string, label = string } in valid UTF-8; ignored"):format(
        what
      )
    )
  end
  return group
end

--- `path` is a real name here: a `$NAME` in it is not a variable.
---@param path string
---@return string
local function norm(path)
  local p = vim.fs.normalize(path, { expand_env = false })
  if vim.fn.has("win32") == 1 then
    p = p:lower()
  end
  return (p:gsub("/+$", ""))
end

--- The names of a listed folder. Neovim resolves the folder of a buffer's name (not on Windows), so a folder that is
--- reached through a link needs its real name, too. Looked up once per configuration; a folder on another computer is not looked at.
---@param folder string
---@return string[]
local function names_of(folder)
  local names = folder_names[folder]
  if not names then
    local base = norm(expand_path(folder))
    names = { base }
    if base:sub(1, 2) ~= "//" then
      local real = norm(normkey(base))
      if real ~= base then
        names[2] = real
      end
    end
    folder_names[folder] = names
  end
  return names
end

--- `path` with the links of its folder resolved; nil where that is no other name. On Windows a buffer keeps the name it
--- was opened with. The file itself is never resolved, and nothing on another computer is looked at.
---@param path string
---@return string|nil
local function real_name(path)
  local p = vim.fs.normalize(path, { expand_env = false })
  local folder, file = p:match("^(.*/)([^/]+)$")
  -- a name with a scheme ("oil://...") is no path
  if not folder or p:sub(1, 2) == "//" or not p:find("^%a?:?/") then
    return nil
  end
  local real = normkey(folder):gsub("/+$", "") .. "/" .. file
  return real ~= p and real or nil
end

--- The direct subfolder of a listed folder that `path` is in, by its name alone.
---@param folders string[]
---@param path string
---@return mdview.BufferGroup|nil
local function by_name(folders, path)
  local p = norm(path)
  for _, folder in ipairs(folders) do
    if type(folder) == "string" and folder ~= "" then
      local names = names_of(folder)
      for _, base in ipairs(names) do
        if p:sub(1, #base + 1) == base .. "/" then
          local sub = p:sub(#base + 2):match("^([^/]+)/")
          if sub then
            local real = vim.fs.normalize(path, { expand_env = false }):sub(#base + 2):match("^([^/]+)/")
            return { key = names[1] .. "/" .. sub, label = real or sub }
          end
        end
      end
    end
  end
  return nil
end

--- The group a folder list gives `path`. Its folder is resolved only when the name is below no listed folder; `M.of`
--- remembers the answer, so that is once per name and not with every redraw.
---@param folders string[]
---@param path string
---@return mdview.BufferGroup|nil
local function by_folders(folders, path)
  local group = by_name(folders, path)
  if group then
    return group
  end
  local real = real_name(path)
  return real and by_name(folders, real) or nil
end

--- The nearest folder with a `.git`.
---@param path string
---@return mdview.BufferGroup|nil
local function by_project(path)
  local root = vim.fs.root(path, ".git")
  if not root then
    return nil
  end
  local tail = vim.fs.basename(root)
  -- The real path as the key: a symlinked tmp or home folder (macOS /var) names one repository one way.
  return { key = norm(vim.uv.fs_realpath(root) or root), label = tail ~= "" and tail or root }
end

---@param path string
---@return mdview.BufferGroup|nil
local function compute(path)
  for _, p in ipairs(providers) do
    local group = ask("provider:" .. p.name, "buffer group provider '" .. p.name .. "'", p.fn, path)
    if group then
      return group
    end
  end
  local cfg = config()
  if cfg == "project" then
    return by_project(path)
  elseif type(cfg) == "function" then
    return ask("config", "browser.buffer_colors", cfg, path)
  elseif type(cfg) == "table" then
    return by_folders(cfg, path)
  end
  return nil
end

--- The group of the file `path` (remembered), or nil.
---@param path string
---@return mdview.BufferGroup|nil
function M.of(path)
  if path == "" or not active() then
    return nil
  end
  local cfg = config()
  if cfg ~= cache_cfg then
    cache_cfg = cfg
    warned.config = nil
    M.invalidate()
  end
  local hit = cache[path]
  if hit ~= nil then
    return hit or nil
  end
  if cache_n >= M.MAX_CACHE then
    M.invalidate()
  end
  local group = compute(path)
  cache[path] = group or false
  cache_n = cache_n + 1
  return group
end

---@param buf integer
---@return string|nil
local function path_of(buf)
  if vim.bo[buf].buftype ~= "" then
    return nil
  end
  local name = api.nvim_buf_get_name(buf)
  return name ~= "" and name or nil
end

--- The color number for `key`: the first free one; with none free, the least
--- used one (so from the ninth group on the colors repeat).
---@param key string
---@param use integer[] how many live groups hold each number
---@return integer
local function take(key, use)
  local best = 1
  for n = 1, M.PALETTE do
    if use[n] < use[best] then
      best = n
    end
  end
  colors[key] = best
  use[best] = use[best] + 1
  return best
end

--- Work out the groups of every listed buffer; what `entry` then answers.
--- Call it once before a list is built.
---@return nil
function M.snapshot()
  snap = {}
  if not active() then
    colors = {}
    return
  end
  ---@type table<integer, mdview.BufferGroup>
  local of, live, order = {}, {}, {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if vim.bo[buf].buflisted then
      local path = path_of(buf)
      local group = path and M.of(path)
      if group then
        of[buf] = group
        if not live[group.key] then
          live[group.key] = true
          order[#order + 1] = group.key
        end
      end
    end
  end
  -- A group keeps its color while one of its buffers is listed.
  local use = {}
  for n = 1, M.PALETTE do
    use[n] = 0
  end
  for key in pairs(colors) do
    if live[key] then
      use[colors[key]] = use[colors[key]] + 1
    else
      colors[key] = nil
    end
  end
  for _, key in ipairs(order) do
    if not colors[key] then
      take(key, use)
    end
  end
  if #order < 2 then
    return
  end
  for buf, group in pairs(of) do
    snap[buf] = { label = group.label, color = colors[group.key] }
  end
end

--- What the last `snapshot` found for `buf`: label and color number, or nil
--- (no group, or fewer than two groups open).
---@param buf integer
---@return mdview.BufferGroupInfo|nil
function M.entry(buf)
  return snap[buf]
end

---@private For tests.
function M._reset()
  providers, warned, colors, snap = {}, {}, {}, {}
  M.invalidate()
  cache_cfg = nil
end

return M
