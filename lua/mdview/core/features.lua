---@module 'mdview.core.features'
-- Which release of the relay and the client bundle each feature needs.
--
-- A plugin manager updates the Lua code from `main`, while relay and client come
-- from the release `install.version` names. An older relay or bundle ignores
-- what it does not know, so without this table a feature just does nothing.
-- Keep docs/installation.md ("Features and the release they need") in step: a
-- spec compares the two.
--
-- A local or `dev.*` build is not judged here (server_args.mismatch dates it
-- against its sources), nor is a version that is not of the form vX.Y.Z.

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@class mdview.Feature
---@field id string
---@field label string how messages and the docs name it
---@field since string first release that has it
---@field relay boolean|nil needs it in the relay
---@field client boolean|nil needs it in the client bundle
---@field used (fun(browser: table): boolean)|nil the configuration asks for it (warn at :MDView start)

---@type mdview.Feature[]
M.list = {
  {
    id = "edit",
    label = ":MDView edit (block editing)",
    since = "v0.4.4",
    relay = true,
    client = true,
    used = function()
      return require("mdview.config").defaults.edit_blocks == true
    end,
  },
  { id = "source", label = ":MDView source (Markdown source view)", since = "v0.4.7", client = true },
  {
    id = "images",
    label = ":MDView images and the image lightbox",
    since = "v0.4.7",
    client = true,
    used = function(browser)
      return browser.images ~= nil and browser.images ~= "inline"
    end,
  },
  {
    id = "click_cursor",
    label = ":MDView clickcursor (a click moves the cursor)",
    since = "v0.4.7",
    relay = true,
    client = true,
    used = function(browser)
      return browser.click_sets_cursor == true
    end,
  },
  {
    id = "link_tabs",
    label = "a linked document in a tab of its own",
    since = "v0.4.7",
    relay = true,
    client = true,
    used = function(browser)
      return browser.link_click == "new_tab"
    end,
  },
  { id = "mermaid", label = "```mermaid blocks as diagrams", since = "v0.4.9", client = true },
  {
    id = "tab_bar",
    label = ":MDView tabbar (a bar of the Neovim tabs in the preview)",
    since = "v0.4.11",
    client = true,
    used = function(browser)
      return browser.tab_bar == true
    end,
  },
  {
    id = "buffer_bar",
    label = ":MDView bufferbar (a bar of the Neovim buffers in the preview)",
    since = "v0.4.12",
    client = true,
    used = function(browser)
      return browser.buffer_bar == true
    end,
  },
  {
    id = "group_bar",
    label = ":MDView groupbar (a bar of the Neovim tabs with their buffers)",
    since = "v0.4.12",
    client = true,
    used = function(browser)
      return browser.group_bar == true
    end,
  },
  { id = "new_buffer", label = "a new Neovim buffer from the preview (Copy menu)", since = "v0.4.12", client = true },
  {
    id = "new_tab",
    label = "a new Neovim buffer in the current window, or in a new tab (Copy menu)",
    since = "v0.4.13",
    client = true,
  },
  {
    id = "close_buffer",
    label = "closing a buffer from the buffer and group bars (×)",
    since = "v0.4.13",
    client = true,
  },
  {
    id = "large_bars",
    label = "the buffer and group bars with many buffers (control messages over 1 KiB)",
    since = "v0.4.14",
    relay = true,
  },
  {
    id = "open_file",
    label = "Open… in the buffer and group bars (a file of the cwd)",
    since = "v0.4.14",
    client = true,
  },
  {
    id = "move_buffer",
    label = "moving a buffer in the buffer and group bars",
    since = "v0.4.14",
    client = true,
  },
  {
    id = "tabline_move",
    label = "a buffer moved in the group bar moves in the tabline order (vim.t.bufs) of its tab",
    since = "v0.4.16",
    client = true,
    used = function(browser)
      return browser.group_bar == true and type(vim.t.bufs) == "table"
    end,
  },
  {
    id = "explorer_icons",
    label = "the explorer and case icons of the group bar (another folder, browser.case_dir)",
    since = "v0.4.15",
    client = true,
    used = function(browser)
      return browser.group_bar == true and type(browser.case_dir) == "string" and browser.case_dir ~= ""
    end,
  },
  {
    id = "dialog_clicks",
    label = "a click in the file dialog shows the file, Shift+click opens it in the background, Ctrl+click keeps the dialog",
    since = "v0.4.20",
    client = true,
  },
  {
    id = "dialog_close",
    label = "closing an open file from the file dialog (×)",
    since = "v0.4.20",
    client = true,
  },
  {
    id = "dialog_folders",
    label = "the buttons for Neovim's cwd and the folder of the document in the file dialog",
    since = "v0.4.20",
    client = true,
  },
  -- Nothing to warn about: an older relay does not say which tabs got a
  -- control, and adapter/control sends again what was sent while a tab opened.
  {
    id = "control_answer",
    label = "a control sent while a tab opens reaches it once (the relay says which tabs got it)",
    since = "v0.4.16",
    relay = true,
  },
  {
    id = "nvim_theme",
    label = "a Neovim colorscheme as preview theme",
    since = "v0.4.9",
    client = true,
    used = function(browser)
      return type(browser.theme) == "string" and browser.theme:match("^nvim") ~= nil
    end,
  },
  {
    id = "magnifier",
    label = ":MDView overlay magnifier (focus zoom)",
    since = "v0.4.9",
    client = true,
    used = function(browser)
      return type(browser.overlays) == "table" and browser.overlays.magnifier == true
    end,
  },
  -- On by default, so not announced at every start: without it a new tab opens,
  -- as before.
  { id = "tab_reuse", label = "reusing the tab of an ended session", since = "v0.4.8", relay = true, client = true },
  -- With an older bundle a picture buffer is left alone, as before (the gate is
  -- in mdview.helper.image_file): that bundle would print the marker.
  { id = "picture_buffers", label = "a picture buffer shown as the picture", since = "v0.4.18", client = true },
  {
    id = "buffer_colors",
    label = "a color strip for open files that belong together (browser.buffer_colors, register_buffer_group)",
    since = "v0.4.21",
    client = true,
    used = function(browser)
      local c = browser.buffer_colors
      return c ~= nil and c ~= false and c ~= "off"
    end,
  },
  -- An older client never asks for the list, and a new theme opens the preview anew.
  {
    id = "live_settings",
    label = "a new theme without a new tab, and the settings for the page",
    since = "v0.4.22",
    client = true,
  },
  -- An older client ignores it and stays the plain preview.
  {
    id = "controls",
    label = "the controls around the preview (browser.controls)",
    since = "v0.4.22",
    client = true,
    used = function(browser)
      return browser.controls == true
    end,
  },
  -- The poller falls back to one request per queue.
  { id = "events", label = "one poll request per tick (GET /events)", since = "v0.4.7", relay = true },
}

---@param version any
---@return integer[]|nil
local function parse(version)
  if type(version) ~= "string" then
    return nil
  end
  local a, b, c = version:match("^v?(%d+)%.(%d+)%.(%d+)$")
  if not a then
    return nil
  end
  return { tonumber(a), tonumber(b), tonumber(c) }
end

---@param have string
---@param need string
---@return boolean # true only when both are comparable and `have` is older
function M.older(have, need)
  local a, b = parse(have), parse(need)
  if not (a and b) then
    return false
  end
  for i = 1, 3 do
    if a[i] ~= b[i] then
      return a[i] < b[i]
    end
  end
  return false
end

---@param id string
---@return mdview.Feature|nil
function M.get(id)
  for _, feature in ipairs(M.list) do
    if feature.id == id then
      return feature
    end
  end
  return nil
end

--- The features the release in use does not have yet, given where relay and
--- client come from.
---@param sources { binary: mdview.AssetChoice, web_root: mdview.AssetChoice }|nil
---@return mdview.Feature[] missing
---@return string version # the release that was judged
function M.missing(sources)
  sources = sources or require("mdview.adapter.server_args").sources()
  local version = (require("mdview.config").defaults.install or {}).version or ""
  local relay = sources.binary.source == "release"
  local client = sources.web_root.source == "release"
  local out = {}
  for _, feature in ipairs(M.list) do
    if ((feature.relay and relay) or (feature.client and client)) and M.older(version, feature.since) then
      out[#out + 1] = feature
    end
  end
  return out, version
end

---@param feature mdview.Feature
---@param version string
---@return string
function M.message(feature, version)
  return (
    "[mdview] %s needs release %s or newer; install.version is %s, so it does nothing. Raise install.version "
    .. "(or remove your override and update the plugin), then :MDView stop and :MDView start."
  ):format(feature.label, feature.since, version)
end

--- Whether the release in use has feature `id`; says nothing.
---@param id string
---@return boolean
function M.available(id)
  local ok, missing = pcall(M.missing)
  if not ok then
    return true
  end
  for _, feature in ipairs(missing) do
    if feature.id == id then
      return false
    end
  end
  return true
end

--- Warn when the release in use is too old for feature `id`.
---@param id string
---@return boolean available
function M.check(id)
  local ok, missing, version = pcall(M.missing)
  if not ok then
    return true
  end
  for _, feature in ipairs(missing) do
    if feature.id == id then
      notify(M.message(feature, version), vim.log.levels.WARN)
      return false
    end
  end
  return true
end

-- Once per session for the features the configuration turns on.
local warned = {}

--- Called when the relay is started.
---@param sources { binary: mdview.AssetChoice, web_root: mdview.AssetChoice }
---@return nil
function M.warn_configured(sources)
  local browser = require("mdview.config.browser").defaults
  local missing, version = M.missing(sources)
  for _, feature in ipairs(missing) do
    if feature.used and feature.used(browser) then
      local msg = M.message(feature, version)
      if not warned[msg] then
        warned[msg] = true
        notify(msg, vim.log.levels.WARN)
      end
    end
  end
end

--- Forget which warnings were shown (tests).
---@internal
---@return nil
function M._reset_warned()
  warned = {}
end

return M
