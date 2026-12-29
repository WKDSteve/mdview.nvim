---@module 'mdview.core.nvim_theme'
-- A Neovim colorscheme as preview theme: `theme = "nvim"` takes the colors of
-- the running editor, `theme = "nvim:<name>"` those of another installed
-- colorscheme.
--
-- The colors travel inside the theme value itself (`nvim_<fg>_<bg>_…`, read by
-- src/client/themes/nvimPalette.ts), so the relay passes them through like any
-- theme name. They are taken when the preview URL is built.
--
-- Another colorscheme is read in a headless Neovim of its own, so the editor's
-- colors are never switched. That child runs this file by path, so the file
-- must not require other modules at the top.

local M = {}

local this_file = debug.getinfo(1, "S").source:sub(2)

---@param theme any
---@return boolean is_nvim
---@return string|nil scheme # nil for the editor's own colorscheme
function M.parse(theme)
  if theme == "nvim" then
    return true, nil
  end
  local scheme = type(theme) == "string" and theme:match("^nvim:([%w_%-%.]+)$") or nil
  return scheme ~= nil, scheme
end

---@param groups string[]
---@param attr "fg"|"bg"
---@return integer|nil
local function color(groups, attr)
  for _, name in ipairs(groups) do
    local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
    if ok and hl[attr] then
      return hl[attr]
    end
  end
  return nil
end

---@param a integer
---@param b integer
---@param share number part of `a`, 0..1
---@return integer
local function mix(a, b, share)
  local out = 0
  for _, shift in ipairs({ 65536, 256, 1 }) do
    local x, y = math.floor(a / shift) % 256, math.floor(b / shift) % 256
    out = out + math.floor(x * share + y * (1 - share) + 0.5) * shift
  end
  return out
end

--- The theme value of the colors in effect.
---@return string
function M.current()
  local dark = vim.o.background ~= "light"
  -- A transparent Normal has no background to take.
  local bg = color({ "Normal" }, "bg") or (dark and 0x0d1117 or 0xffffff)
  local fg = color({ "Normal" }, "fg") or (dark and 0xf0f6fc or 0x1f2328)
  local muted = color({ "Comment" }, "fg") or mix(fg, bg, 0.6)
  local block = color({ "NormalFloat", "Pmenu" }, "bg")
  if not block or block == bg then
    block = mix(fg, bg, 0.05)
  end
  local colors = {
    fg,
    bg,
    muted,
    color({ "WinSeparator", "VertSplit" }, "fg") or mix(fg, bg, 0.25),
    mix(fg, bg, 0.12), -- inline code
    block, -- code block
    color({ "@markup.link.url", "Underlined", "Function" }, "fg") or fg,
    muted, -- quote
    mix(fg, bg, 0.04), -- table stripe
    color({ "Visual", "Search" }, "bg") or mix(fg, bg, 0.2),
    color({ "@markup.heading", "Title" }, "fg") or fg,
  }
  local parts = { "nvim" }
  for _, value in ipairs(colors) do
    parts[#parts + 1] = ("%06x"):format(value)
  end
  return table.concat(parts, "_")
end

--- The runtimepath entry that has colorscheme `name` but is not loaded yet
--- (a lazy-loaded or `opt` plugin).
---@param name string
---@return string|nil
local function unloaded_dir(name)
  if #vim.api.nvim_get_runtime_file("colors/" .. name .. ".*", false) > 0 then
    return nil
  end
  local patterns = {
    { vim.fn.stdpath("data") .. "/lazy", "*/colors/" .. name .. ".*" },
    { vim.o.packpath, "pack/*/opt/*/colors/" .. name .. ".*" },
  }
  for _, pattern in ipairs(patterns) do
    local found = vim.fn.globpath(pattern[1], pattern[2], true, true)
    if found[1] then
      return vim.fs.dirname(vim.fs.dirname(found[1]))
    end
  end
  return nil
end

---@type table<string, string>
local cache = {}

---@param name string
---@return string|nil value, string|nil err
function M.of(name)
  local key = vim.o.background .. ":" .. name
  if cache[key] then
    return cache[key]
  end
  local rtp = vim.o.runtimepath
  local extra = unloaded_dir(name)
  if extra then
    rtp = rtp .. "," .. extra
  end
  local script = table.concat({
    "vim.o.runtimepath = vim.env.MDVIEW_RTP",
    "vim.o.background = vim.env.MDVIEW_BACKGROUND",
    "local ok, err = pcall(vim.cmd.colorscheme, vim.env.MDVIEW_SCHEME)",
    "if not ok then io.stderr:write(tostring(err)) vim.cmd('cquit 1') end",
    "io.stdout:write(dofile(vim.env.MDVIEW_MODULE).current())",
  }, " ")
  local ok, done = pcall(function()
    return vim
      .system({ vim.v.progpath, "-n", "-i", "NONE", "--headless", "-u", "NONE", "-c", "lua " .. script, "-c", "qa!" }, {
        text = true,
        env = {
          MDVIEW_RTP = rtp,
          MDVIEW_BACKGROUND = vim.o.background,
          MDVIEW_SCHEME = name,
          MDVIEW_MODULE = this_file,
        },
      })
      :wait(5000) ---@diagnostic disable-line: param-type-mismatch -- a false positive: a spec sets vim.system = vim.fn.jobstart
  end)
  ---@cast done vim.SystemCompleted
  local value = ok and done.code == 0 and (done.stdout or ""):match("^nvim_[%x_]+$") or nil
  if not value then
    local why = ok and vim.trim(done.stderr or "") or tostring(done)
    return nil, ("colorscheme %q could not be read%s"):format(name, why ~= "" and (": " .. why) or "")
  end
  cache[key] = value
  return value
end

--- The value to put into `?theme=` for a configured theme.
---@param theme string
---@return string value
---@return string|nil err # set when a colorscheme could not be read (value is "github")
function M.resolve(theme)
  local is_nvim, scheme = M.parse(theme)
  if not is_nvim then
    return theme
  end
  if not scheme or scheme == vim.g.colors_name then
    return M.current()
  end
  local value, err = M.of(scheme)
  if not value then
    return "github", err
  end
  return value
end

--- `resolve`, with the failure told to the user.
---@param theme string
---@return string
function M.url_value(theme)
  local value, err = M.resolve(theme)
  if err then
    require("lib.nvim.notify").create("").notify("[mdview] " .. err .. "; using github", vim.log.levels.WARN)
  end
  return value
end

---@internal
function M._reset_cache()
  cache = {}
end

return M
