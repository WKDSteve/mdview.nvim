---@module 'mdview.core.settings'
-- Everything the preview may switch in Neovim: one list of settings and one of
-- actions, from which the page builds its controls.
--
-- The page asks over the existing /nav queue (no new relay route):
--   "mdview-set:list"           send the list; this tab gets every later change
--   "mdview-set:<id>=<value>"   change one setting
--   "mdview-set:reset:<id>"     back to what setup() (or the default) says
--   "mdview-run:<id>[=<arg>]"   run an action
-- and the answer is one control message, `{"settings": {...}}` (`M.state`).
--
-- It is an allow-list: an id that is not in it, or a value the setting does not
-- take, is refused. Nothing from the page is ever run as a command. What starts
-- a program, names a path or an address, or holds a Lua function is in
-- `M.LOCKED`, with the reason the page shows. Every key of DEFAULTS.lua is in
-- one of the two lists (settings_spec).
--
-- A setting goes through the same code as its :MDView command, so both do the
-- same thing and say the same thing in Neovim.

local M = {}

M.SET = "mdview-set:"
M.RUN = "mdview-run:"

---@class mdview.Setting
---@field id string the config path, or a name of its own for a state that is no option
---@field group string
---@field label string
---@field hint string|nil
---@field kind "switch"|"choice"|"number"|"text"
---@field values string[]|nil what a "choice" takes, or what a "text" suggests
---@field min number|nil
---@field max number|nil
---@field step number|nil
---@field command string|nil the :MDView command that does the same
---@field later boolean|nil applies at the next :MDView start
---@field path string|nil the config path behind it, when `id` is not one
---@field expose (fun(raw: any): any)|nil the config value as the page sees it
---@field get (fun(): any)|nil a state that is not in the config
---@field set fun(value: any, raw: any) `raw`: the config value, on a reset only
---@field accepts (fun(value: string): boolean)|nil for "text"
---@field session boolean|nil never kept for the next session

---@class mdview.SettingAction
---@field id string
---@field group string
---@field label string
---@field command string
---@field in_nvim boolean|nil shows something in Neovim
---@field args string[]|nil the arguments it takes (one, optional)
---@field run fun(arg: string|nil)

---@param path string
---@return table parent, string key
local function slot(path)
  local parent = require("mdview.config").defaults
  local parts = vim.split(path, ".", { plain = true })
  for i = 1, #parts - 1 do
    if type(parent[parts[i]]) ~= "table" then
      parent[parts[i]] = {}
    end
    parent = parent[parts[i]]
  end
  return parent, parts[#parts]
end

---@param path string
---@return any
local function read(path)
  local parent, key = slot(path)
  return parent[key]
end

---@param path string
---@param value any
---@return nil
local function write(path, value)
  local parent, key = slot(path)
  parent[key] = value
end

---@param name string
---@return table
local function cmd(name)
  return require("mdview.bindings.usrcmds." .. name)
end

---@param value any
---@return boolean
local function truthy(value)
  return value == true
end

---@param value any
---@return boolean
local function not_false(value)
  return value ~= false
end

--- A setter that runs `:MDView <name> on|off`.
---@param name string
---@param ... string # further arguments of the module's run()
---@return fun(value: boolean)
local function on_off(name, ...)
  local more = { ... }
  return function(value)
    cmd(name).run(value and "on" or "off", unpack(more))
  end
end

--- A setter for an option that has no command: write it and tell the open tabs.
---@param path string
---@param field string # the control field of the client
---@return fun(value: any)
local function live(path, field)
  return function(value)
    write(path, value)
    require("mdview.adapter.control").broadcast({ [field] = value })
  end
end

--- A setter for an option that is read whenever it is needed.
---@param path string
---@return fun(value: any)
local function plain(path)
  return function(value)
    write(path, value)
  end
end

-- ---- the theme: a style and, for most, light or dark ---------------------------

---@param theme any
---@return string style
---@return "light"|"dark"|"system" scheme
local function split_theme(theme)
  theme = type(theme) == "string" and theme or ""
  if not require("mdview.core.nvim_theme").parse(theme) then
    for _, scheme in ipairs({ "light", "dark" }) do
      local style = theme:match("^(.+)%-" .. scheme .. "$")
      if style then
        return style, scheme
      end
    end
  end
  return theme, "system"
end

--- A Neovim colorscheme brings its own light or dark.
---@param style string
---@param scheme string
---@return string
local function join_theme(style, scheme)
  if scheme == "system" or require("mdview.core.nvim_theme").parse(style) then
    return style
  end
  return style .. "-" .. scheme
end

-- ---- the settings ----------------------------------------------------------------

---@type mdview.Setting[]
M.SETTINGS = {
  {
    id = "browser.theme",
    group = "appearance",
    label = "Style",
    hint = "How the document looks",
    kind = "choice",
    command = "theme",
    expose = function(raw)
      return (split_theme(raw))
    end,
    set = function(value)
      local _, scheme = split_theme(read("browser.theme"))
      cmd("theme").run(join_theme(value, scheme))
    end,
  },
  {
    id = "scheme",
    path = "browser.theme",
    group = "appearance",
    label = "Light or dark",
    kind = "choice",
    values = { "system", "light", "dark" },
    command = "theme",
    expose = function(raw)
      return (select(2, split_theme(raw)))
    end,
    set = function(value)
      local style = split_theme(read("browser.theme"))
      cmd("theme").run(join_theme(style, value))
    end,
  },
  {
    id = "browser.zoom",
    group = "appearance",
    label = "Text size",
    kind = "number",
    min = 0.5,
    max = 3,
    step = 0.1,
    command = "zoom",
    set = function(value)
      cmd("zoom").run(tostring(value))
    end,
  },
  {
    id = "browser.highlighter",
    group = "appearance",
    label = "Colors in code",
    hint = "shiki is exact and heavier, nvim takes the colors of the buffer",
    kind = "choice",
    values = { "hljs", "shiki", "nvim", "none" },
    set = function(value)
      live("browser.highlighter", "highlighter")(value)
      -- "nvim" paints what Neovim sends with the text (core/fence_spans).
      if value == "nvim" and require("mdview.core.state").get_server() then
        local buf = vim.api.nvim_get_current_buf()
        if require("mdview.helper.previewable").is(buf) then
          require("mdview.bindings.autocmds.live_push").push_buffer_changes(buf, { full = true })
        end
      end
    end,
  },

  {
    id = "browser.controls",
    group = "appearance",
    label = "Show all controls",
    hint = "Off leaves the document and the bars",
    kind = "switch",
    command = "controls",
    expose = truthy,
    set = on_off("controls"),
  },

  {
    id = "browser.images",
    group = "reading",
    label = "Pictures",
    kind = "choice",
    values = { "inline", "collapsed", "off" },
    command = "images",
    set = function(value)
      cmd("images").run(value)
    end,
  },
  {
    id = "browser.preserve_blank_lines",
    group = "reading",
    label = "Keep blank lines",
    kind = "switch",
    command = "blanklines",
    expose = truthy,
    set = on_off("blanklines"),
  },
  {
    id = "reveal",
    group = "reading",
    label = "Show private blocks",
    kind = "switch",
    command = "reveal",
    get = function()
      return cmd("reveal")._revealed == true
    end,
    set = on_off("reveal"),
  },
  {
    id = "browser.overlays.toc",
    group = "reading",
    label = "Outline",
    kind = "switch",
    command = "overlay toc",
    expose = truthy,
    set = function(value)
      cmd("overlay").run("toc", value and "on" or "off")
    end,
  },
  {
    id = "browser.external_links",
    group = "reading",
    label = "Web links open in",
    kind = "choice",
    values = { "new_tab", "same_tab" },
    set = live("browser.external_links", "externalLinks"),
  },
  {
    id = "browser.link_click",
    group = "reading",
    label = "Linked documents open in",
    kind = "choice",
    values = { "same_tab", "new_tab" },
    set = live("browser.link_click", "linkClick"),
  },

  {
    id = "edit_blocks",
    group = "writing",
    label = "Edit in the page",
    hint = "Click a block to change its Markdown",
    kind = "switch",
    command = "edit",
    expose = truthy,
    set = on_off("edit"),
  },
  {
    id = "write",
    group = "writing",
    label = "Write mode",
    hint = "The caret and block editing together",
    kind = "switch",
    command = "write",
    get = function()
      return cmd("write").is_on()
    end,
    set = on_off("write"),
  },
  {
    id = "browser.click_sets_cursor",
    group = "writing",
    label = "A click moves the Neovim cursor",
    kind = "switch",
    command = "clickcursor",
    expose = truthy,
    set = on_off("clickcursor"),
  },
  {
    id = "sync_checkboxes",
    group = "writing",
    label = "Tick boxes in the page",
    kind = "switch",
    expose = not_false,
    set = live("sync_checkboxes", "syncCheckboxes"),
  },
  {
    id = "sync_fields",
    group = "writing",
    label = "Fill in fields in the page",
    kind = "switch",
    expose = not_false,
    set = live("sync_fields", "syncFields"),
  },
  {
    id = "browser.write_back_save_debounce_ms",
    group = "writing",
    label = "Save after an edit (ms)",
    hint = "0 changes the buffer only",
    kind = "number",
    min = 0,
    max = 60000,
    step = 500,
    expose = function(raw)
      return type(raw) == "number" and raw or 0
    end,
    set = plain("browser.write_back_save_debounce_ms"),
  },

  {
    id = "browser.group_bar",
    group = "files",
    label = "Group bar",
    kind = "switch",
    command = "groupbar",
    expose = truthy,
    set = on_off("tabbar", "groupbar"),
  },
  {
    id = "browser.tab_bar",
    group = "files",
    label = "Tab bar",
    kind = "switch",
    command = "tabbar",
    expose = truthy,
    set = on_off("tabbar", "tabbar"),
  },
  {
    id = "browser.buffer_bar",
    group = "files",
    label = "Buffer bar",
    kind = "switch",
    command = "bufferbar",
    expose = truthy,
    set = on_off("tabbar", "bufferbar"),
  },
  {
    id = "browser.buffer_colors",
    group = "files",
    label = "Colors for files that belong together",
    hint = "plugins: only what another plugin groups",
    kind = "choice",
    values = { "plugins", "project", "off" },
    -- A list of folders or a function is the user's own: shown, and kept by a
    -- reset, but not made here.
    expose = function(raw)
      if raw == nil or raw == false then
        return "plugins"
      end
      return (raw == "project" or raw == "off") and raw or "custom"
    end,
    set = function(value, raw)
      if value == "custom" then
        write("browser.buffer_colors", raw)
      elseif value == "plugins" then
        write("browser.buffer_colors", false)
      else
        write("browser.buffer_colors", value)
      end
      require("mdview.core.buffer_groups").invalidate()
      require("mdview.core.tab_bar").schedule()
    end,
  },
  {
    id = "pin",
    group = "files",
    label = "Hold this document",
    kind = "switch",
    command = "pin",
    get = function()
      return require("mdview.core.pin").is_pinned()
    end,
    set = on_off("pin"),
  },
  {
    id = "browser.behavior",
    group = "files",
    label = "Another buffer in Neovim",
    kind = "choice",
    values = { "reuse", "new_tab", "manual" },
    set = plain("browser.behavior"),
  },
  {
    id = "browser.auto_reload",
    group = "files",
    label = "Reload files changed on disk",
    kind = "switch",
    expose = not_false,
    set = function(value)
      write("browser.auto_reload", value)
      if require("mdview.core.state").get_server() then
        -- Stops by itself when the option is off.
        require("mdview.bindings.autocmds.auto_reload").attach()
      end
    end,
  },
  {
    id = "any_file",
    group = "files",
    label = "Preview any text file",
    kind = "switch",
    later = true,
    expose = truthy,
    set = function(value)
      write("any_file", value)
      -- As config.merge: the autocommands go by ft_pattern.
      local config = require("mdview.config")
      local initial = config.initial_value("ft_pattern")
      if value then
        write("ft_pattern", { "*" })
      elseif config.initial_value("any_file") == true then
        write("ft_pattern", vim.deepcopy(require("mdview.config.DEFAULTS").ft_pattern))
      else
        write("ft_pattern", initial)
      end
    end,
  },

  {
    id = "browser.cursor_marker",
    group = "presenting",
    label = "Neovim cursor",
    kind = "choice",
    values = { "line", "caret", "block", "section", "off" },
    command = "cursor",
    set = function(value)
      cmd("cursor").run(value)
    end,
  },
  {
    id = "browser.cursor_blink",
    group = "presenting",
    label = "Blinking block cursor",
    kind = "switch",
    expose = function(raw)
      return require("mdview.core.cursor_blink").normalize(raw) ~= false
    end,
    set = function(value, raw)
      if raw ~= nil then
        value = raw
      end
      write("browser.cursor_blink", value)
      require("mdview.adapter.control").broadcast({
        cursorBlink = require("mdview.core.cursor_blink").normalize(value),
      })
    end,
  },
  {
    id = "browser.cursor_paragraph",
    group = "presenting",
    label = "Tint the paragraph with the cursor",
    kind = "switch",
    command = "paragraph",
    expose = truthy,
    set = on_off("paragraph"),
  },
  {
    id = "browser.selection_sync",
    group = "presenting",
    label = "Show the visual selection",
    kind = "switch",
    command = "selection",
    expose = truthy,
    set = on_off("selection"),
  },
  {
    id = "browser.spotlight_sync",
    group = "presenting",
    label = "Show spotlights",
    kind = "switch",
    command = "spotlight",
    expose = not_false,
    set = on_off("spotlight"),
  },
  {
    id = "browser.overlays.keycast",
    session = true, -- shows what is typed: asked for each time
    group = "presenting",
    label = "Show pressed keys",
    kind = "switch",
    command = "overlay keycast",
    expose = truthy,
    set = function(value)
      cmd("overlay").run("keycast", value and "on" or "off")
    end,
  },
  {
    id = "browser.overlays.magnifier",
    group = "presenting",
    label = "Magnifier",
    kind = "switch",
    command = "overlay magnifier",
    expose = truthy,
    set = function(value)
      cmd("overlay").run("magnifier", value and "on" or "off")
    end,
  },
  {
    id = "follow",
    group = "presenting",
    label = "Scroll along with Neovim",
    kind = "switch",
    command = "sync",
    get = function()
      return not require("mdview.bindings.autocmds.scroll_sync").is_paused()
    end,
    set = function(value)
      cmd("sync").run(value and "resume" or "pause")
    end,
  },
  {
    id = "scroll_sync",
    group = "presenting",
    label = "Scroll sync",
    kind = "switch",
    later = true,
    expose = truthy,
    set = plain("scroll_sync"),
  },
  {
    id = "scroll_sync_mode",
    group = "presenting",
    label = "Where the cursor line lands",
    kind = "choice",
    values = { "top", "cursor" },
    set = plain("scroll_sync_mode"),
  },
  {
    id = "scroll_sync_top_offset",
    group = "presenting",
    label = "Distance from the top",
    kind = "number",
    min = 0,
    max = 1,
    step = 0.02,
    set = plain("scroll_sync_top_offset"),
  },
  {
    id = "experimental.reverse_scroll",
    group = "presenting",
    label = "Scrolling the page moves Neovim",
    kind = "switch",
    later = true,
    expose = truthy,
    set = plain("experimental.reverse_scroll"),
  },

  {
    id = "browser.display_lang",
    session = true, -- sends the text of other documents out: asked for each time
    group = "language",
    label = "Show the document in",
    hint = "A language code, or off; the text goes to your translation engine",
    kind = "text",
    command = "lang",
    expose = function(raw)
      return type(raw) == "string" and raw or "off"
    end,
    accepts = function(value)
      return value == "off" or (#value <= 16 and value:match("^%a%a[%w_%-]*$") ~= nil)
    end,
    set = function(value)
      -- Not through run(): "open" and "tabs" are words of the command, not languages.
      local lang = cmd("lang")
      if value ~= "off" and vim.tbl_contains(lang.values, value) and not vim.tbl_contains(lang.codes, value) then
        return
      end
      lang.run(value)
    end,
  },
  {
    id = "browser.display_lang_trigger",
    group = "language",
    label = "Translate",
    kind = "choice",
    values = { "idle", "save", "manual" },
    set = plain("browser.display_lang_trigger"),
  },

  {
    id = "breadcrumbs",
    group = "session",
    label = "Record where you have been",
    kind = "switch",
    later = true,
    expose = not_false,
    set = plain("breadcrumbs"),
  },
  {
    id = "file_log",
    session = true, -- writes to the disk: asked for each time
    group = "session",
    label = "Write a log file",
    kind = "switch",
    command = "file-log",
    get = function()
      return (require("mdview.adapter.log").file_log_state()) == true
    end,
    set = function(value)
      cmd("file_log")[value and "on" or "off"]()
    end,
  },
}

---@return string[]
local function language_codes()
  return vim.list_extend({ "off" }, cmd("lang").codes)
end

-- ---- the actions -----------------------------------------------------------------

---@type mdview.SettingAction[]
M.ACTIONS = {
  {
    id = "source",
    group = "reading",
    label = "Show the Markdown source, or the page",
    command = "source",
    run = function()
      cmd("source").run("toggle")
    end,
  },
  {
    id = "view",
    group = "files",
    label = "Open a built-in view",
    command = "view",
    in_nvim = true,
    args = { "tasks", "testing" },
    run = function(arg)
      require("mdview.core.views").open(arg or "tasks")
    end,
  },
  {
    id = "lang.refresh",
    group = "language",
    label = "Translate again",
    command = "lang refresh",
    run = function()
      cmd("lang").run("refresh")
    end,
  },
  {
    id = "lang.open",
    group = "language",
    label = "Open a tab in another language",
    command = "lang open",
    args = cmd("lang").codes,
    run = function(arg)
      cmd("lang").run("open", arg)
    end,
  },
  {
    id = "lang.close",
    group = "language",
    label = "Forget the tabs of other languages",
    command = "lang close all",
    run = function()
      cmd("lang").run("close", "all")
    end,
  },
  {
    id = "refresh",
    group = "session",
    label = "Bring the preview up to date",
    command = "refresh",
    run = function()
      cmd("refresh").run()
    end,
  },
  {
    id = "open",
    group = "session",
    label = "Open another browser tab",
    command = "open",
    run = function()
      cmd("open").run()
    end,
  },
  {
    id = "stop",
    group = "session",
    label = "Stop the preview",
    command = "stop",
    run = function()
      cmd("stop").run()
    end,
  },
  {
    id = "log",
    group = "session",
    label = "Show the log",
    command = "log",
    in_nvim = true,
    args = { "trace", "debug", "info", "warn", "error" },
    run = function(arg)
      local log = cmd("log")
      log.show_ring(arg and log.LEVELS[arg] or nil)
    end,
  },
  {
    id = "log.export",
    group = "session",
    label = "Save the log as a file",
    command = "log export",
    run = function()
      cmd("log").export_ring(nil)
    end,
  },
  {
    id = "weblogs",
    group = "session",
    label = "Show what the page reported",
    command = "weblogs",
    in_nvim = true,
    run = function()
      cmd("show_weblogs").run()
    end,
  },
  {
    id = "breadcrumbs.show",
    group = "session",
    label = "Show where you have been",
    command = "breadcrumbs",
    in_nvim = true,
    run = function()
      cmd("breadcrumbs").show()
    end,
  },
  {
    id = "breadcrumbs.export",
    group = "session",
    label = "Save where you have been as a file",
    command = "breadcrumbs export",
    run = function()
      cmd("breadcrumbs").export(nil)
    end,
  },
  {
    id = "breadcrumbs.clear",
    group = "session",
    label = "Forget where you have been",
    command = "breadcrumbs clear",
    run = function()
      cmd("breadcrumbs").clear()
    end,
  },
  {
    id = "diagnose",
    group = "session",
    label = "Write a diagnostics report",
    command = "diagnose",
    in_nvim = true,
    run = function()
      cmd("diagnose").run(nil)
    end,
  },
}

-- ---- what stays in the config ------------------------------------------------------

local PROGRAM = "decides which program is started"
local PLACE = "a path or an address"
local START = "is settled before the page exists"
local TUNING = "fine tuning"
local EDITOR = "belongs to the editor"

--- Options the page names but does not change, with the reason.
---@type table<string, string>
M.LOCKED = {
  ft_pattern = EDITOR,
  keymaps = EDITOR,
  server_cwd = PROGRAM,
  ["browser.browser"] = PROGRAM,
  ["browser.browser_cmd"] = PROGRAM,
  ["browser.browser_args"] = PROGRAM,
  ["browser.autodetect_browser"] = PROGRAM,
  ["dev.binary_path"] = PROGRAM,
  ["dev.web_root"] = PROGRAM,
  ["standalone.binary_path"] = PROGRAM,
  ["install.repo"] = PROGRAM,
  ["install.version"] = PROGRAM,
  file_log_path = PLACE,
  log_buffer_name = PLACE,
  ["browser.open_url"] = PLACE,
  ["browser.case_dir"] = PLACE,
  server_port = START,
  open_preview_tab = START,
  deps_popup = START,
  ["shared_relay.enabled"] = START,
  ["shared_relay.heartbeat_ms"] = START,
  ["shared_relay.idle_timeout_s"] = START,
  ["start.push_strategy"] = START,
  ["start.try_push_opts"] = START,
  ["start.wait_timeout_ms"] = START,
  ["browser.open_mode"] = START,
  ["browser.browser_autostart"] = START,
  ["browser.browser_autoclose"] = START,
  ["browser.focus"] = START,
  ["browser.require_display"] = START,
  ["browser.stop_on_browser_exit"] = START,
  ["browser.reuse_orphan_tab"] = START,
  live_push_throttle_ms = TUNING,
  scroll_sync_throttle_ms = TUNING,
  ["transport.health_poll_ms"] = TUNING,
  ["transport.health_timeout_ms"] = TUNING,
  ["transport.max_retries"] = TUNING,
  ["transport.base_retry_ms"] = TUNING,
  ["transport.inbound_poll_ms"] = TUNING,
  ["browser.auto_reload_ms"] = TUNING,
  ["browser.spotlight_max_matches"] = TUNING,
  ["browser.display_lang_debounce_ms"] = TUNING,
  ["browser.display_lang_max_tabs"] = TUNING,
  ["browser.display_lang_source"] = "part of setting up translation",
  ["browser.display_lang_engine"] = "decides where your text is sent",
  ["browser.transform"] = "a Lua function",
  ["browser.keycast.scope"] = "would show typed text, passwords included",
  ["experimental.click_navigate"] = "carries every click of the page to Neovim",
  ["experimental.webtransport"] = "for development",
  ["experimental.line_diff"] = "for development",
  debug = "for development",
  debug_preview = "for development",
}

-- ---- the state ---------------------------------------------------------------------

---@type table<string, mdview.Setting>
local by_id = {}
for _, item in ipairs(M.SETTINGS) do
  by_id[item.id] = item
end
---@type table<string, mdview.SettingAction>
local action_by_id = {}
for _, action in ipairs(M.ACTIONS) do
  action_by_id[action.id] = action
end

---@param item mdview.Setting
---@param raw any
---@return any
local function exposed(item, raw)
  if item.expose then
    return item.expose(raw)
  end
  return raw
end

---@param item mdview.Setting
---@return any
local function current(item)
  if item.get then
    return item.get()
  end
  return exposed(item, read(item.path or item.id))
end

--- What a "choice" takes now, or a "text" suggests.
---@param item mdview.Setting
---@return string[]|nil
local function values_of(item)
  if item.id == "browser.theme" then
    return cmd("theme").completion
  elseif item.id == "browser.display_lang" then
    return language_codes()
  end
  return item.values
end

--- Whether setup() names the option behind `item`.
---@param item mdview.Setting
---@return boolean
local function from_config(item)
  return require("mdview.config").is_set(item.path or item.id)
end

---@param item mdview.Setting
---@return boolean
local function has_option(item)
  return item.get == nil or item.id == "file_log"
end

--- The lists and every value, as the page gets them.
---@return table
function M.state()
  local config = require("mdview.config")
  local items = {}
  for _, item in ipairs(M.SETTINGS) do
    local value = current(item)
    local values = values_of(item)
    if item.kind == "choice" and value ~= nil and not vim.tbl_contains(values or {}, value) then
      -- A value of the user's own ("nvim:<colorscheme>", a list of folders).
      values = vim.list_extend({ value }, values or {})
    end
    local entry = {
      id = item.id,
      group = item.group,
      label = item.label,
      hint = item.hint,
      kind = item.kind,
      values = values,
      min = item.min,
      max = item.max,
      step = item.step,
      command = item.command,
      later = item.later,
      value = value,
    }
    if has_option(item) then
      entry.fromConfig = from_config(item)
      entry.changed = value ~= exposed(item, config.initial_value(item.path or item.id))
    end
    items[#items + 1] = entry
  end
  local actions = {}
  for _, action in ipairs(M.ACTIONS) do
    actions[#actions + 1] = {
      id = action.id,
      group = action.group,
      label = action.label,
      command = action.command,
      inNvim = action.in_nvim,
      args = action.args,
    }
  end
  local locked = {}
  for id, why in pairs(M.LOCKED) do
    locked[#locked + 1] = { id = id, why = why }
  end
  table.sort(locked, function(a, b)
    return a.id < b.id
  end)
  return { items = items, actions = actions, locked = locked }
end

-- ---- the tabs that show it -----------------------------------------------------------

--- The rooms that asked for the list this session, each with what it was last sent.
---@type table<string, table>
local rooms = {}

---@param room string
---@param state table|nil
---@return nil
local function push(room, state)
  state = state or M.state()
  rooms[room] = state
  require("mdview.adapter.control").send({ settings = state }, room)
end

--- Something may have changed (a :MDView command ran): tell the tabs that show
--- the settings. Nothing is sent when nothing did.
---@return nil
function M.changed()
  if next(rooms) == nil or not require("mdview.core.state").get_server() then
    return
  end
  local state = M.state()
  for room, last in pairs(rooms) do
    if not vim.deep_equal(last, state) then
      push(room, state)
    end
  end
end

--- Whether a tab shows the settings.
---@return boolean
function M.watched()
  return next(rooms) ~= nil
end

-- ---- what stays -----------------------------------------------------------------------

--- Options setup() names that the page changed, with the value the page left.
--- They go back when the session ends.
---@type table<string, { now: any }>
local borrowed = {}

---@param path string
---@param value any
---@return nil
local function write_option(path, value)
  write(path, type(value) == "table" and vim.deepcopy(value) or value)
  if path == "any_file" then
    -- As config.merge: the autocommands go by ft_pattern.
    by_id.any_file.set(value)
  end
end

--- After a change from the page: keep it for the next start, or note that it
--- ends with this session.
---@param item mdview.Setting
---@return nil
local function settle(item)
  if not has_option(item) then
    return
  end
  local path = item.path or item.id
  local value = read(path)
  if from_config(item) then
    borrowed[path] = { now = vim.deepcopy(value) }
    return
  end
  if item.session then
    return
  end
  if vim.deep_equal(value, require("mdview.config").initial_value(path)) then
    value = nil
  end
  require("mdview.core.remember").keep(path, value)
end

--- Whether `value` is one the page could have set for `item`.
---@param item mdview.Setting
---@param value any
---@return boolean
local function plausible(item, value)
  local shown = exposed(item, value)
  if item.kind == "switch" then
    return type(value) == "boolean"
  elseif item.kind == "number" then
    return type(value) == "number" and value >= item.min and value <= item.max
  elseif item.kind == "choice" then
    return (type(value) == "string" or value == false) and vim.tbl_contains(values_of(item) or {}, shown)
  end
  return type(value) == "string" and item.accepts ~= nil and item.accepts(value)
end

--- Before the preview starts: what the page left last time, where setup() says
--- nothing and nobody changed the option since.
---@return nil
function M.restore()
  local config = require("mdview.config")
  local kept = require("mdview.core.remember").read()
  for _, item in ipairs(M.SETTINGS) do
    local path = item.path or item.id
    local value = kept[path]
    if
      value ~= nil
      and item.path == nil -- a second view of an option ("scheme"): the option itself decides
      and has_option(item)
      and not item.session
      and not from_config(item)
      and plausible(item, value)
      and vim.deep_equal(read(path), config.initial_value(path))
    then
      write_option(path, value)
    end
  end
end

--- The session ended: forget the tabs, and what setup() says holds again
--- (unless a command changed it after the page did).
---@return nil
function M.reset()
  rooms = {}
  for path, left in pairs(borrowed) do
    if vim.deep_equal(read(path), left.now) then
      write_option(path, require("mdview.config").initial_value(path))
    end
  end
  borrowed = {}
end

-- ---- requests ------------------------------------------------------------------------

--- Is `href` (from /nav) a request of the settings?
---@param href any
---@return boolean
function M.is_request(href)
  return type(href) == "string" and (href:sub(1, #M.SET) == M.SET or href:sub(1, #M.RUN) == M.RUN)
end

---@param room string
---@param text string
---@return nil
local function tell(room, text)
  pcall(require("mdview.adapter.control").send, { notice = text, noticeKind = "warn" }, room)
end

--- `text` as a value `item` takes, or nil.
---@param item mdview.Setting
---@param text string
---@return any
function M.parse_value(item, text)
  if item.kind == "switch" then
    if text == "true" then
      return true
    elseif text == "false" then
      return false
    end
    return nil
  elseif item.kind == "number" then
    -- No "1e9", "0x10", "nan": digits, and at most one point.
    if #text > 12 or not (text:match("^%d+$") or text:match("^%d+%.%d+$")) then
      return nil
    end
    local n = tonumber(text)
    return n and n >= item.min and n <= item.max and n or nil
  elseif item.kind == "choice" then
    return vim.tbl_contains(values_of(item) or {}, text) and text or nil
  end
  return item.accepts and item.accepts(text) and text or nil
end

--- Apply `value` and report back to the tab when it did not take.
---@param room string
---@param item mdview.Setting
---@param value any
---@param raw any
---@return nil
local function apply(room, item, value, raw)
  local ok, err = pcall(function()
    require("mdview.adapter.control").also(room, function()
      item.set(value, raw)
    end)
  end)
  if not ok then
    require("mdview.helper.log").debug("settings: " .. item.id .. ": " .. tostring(err), nil, "settings", true)
  end
  local now = current(item)
  local taken = now == value
  if type(now) == "number" and type(value) == "number" then
    taken = math.abs(now - value) < 0.01 -- the zoom keeps two decimals
  end
  if not ok or not taken then
    tell(room, item.label .. ": not changed, Neovim says why")
  else
    settle(item)
  end
  M.changed()
  -- Also when nothing changed: a control of the page that moved goes back.
  push(room)
end

---@param room string
---@param arg string
---@return nil
local function handle_set(room, arg)
  if arg == "list" then
    push(room)
    return
  end
  local reset_id = arg:match("^reset:(.+)$")
  if reset_id then
    local item = by_id[reset_id]
    if not item or not has_option(item) then
      tell(room, "There is nothing to reset")
      return
    end
    local raw = require("mdview.config").initial_value(item.path or item.id)
    apply(room, item, exposed(item, raw), raw)
    return
  end
  local id, text = arg:match("^([%w_.]+)=(.*)$")
  local item = id and by_id[id]
  if not item then
    tell(room, "This setting is not changed from the page")
    return
  end
  local value = M.parse_value(item, text)
  if value == nil then
    tell(room, item.label .. ": that value is not possible")
    push(room)
    return
  end
  apply(room, item, value)
end

---@param room string
---@param arg string
---@return nil
local function handle_run(room, arg)
  local id, value = arg:match("^([%w_.]+)=(.*)$")
  local action = action_by_id[id or arg]
  if not action or (value and not vim.tbl_contains(action.args or {}, value)) then
    tell(room, "This is not done from the page")
    return
  end
  local busy = require("mdview.core.busy")
  local mode = action.in_nvim and busy.mode() or nil
  if mode then
    busy.notice(room, mode, "try again once it is back in Normal mode", function()
      handle_run(room, arg)
    end)
    return
  end
  local ok, err = pcall(function()
    require("mdview.adapter.control").also(room, function()
      action.run(value)
    end)
  end)
  if not ok then
    tell(room, action.label .. ": " .. tostring(err))
  end
  M.changed()
end

--- Act on a request of the tab that watches `room`.
---@param room string
---@param href string
---@return nil
function M.handle(room, href)
  if href:sub(1, #M.SET) == M.SET then
    handle_set(room, href:sub(#M.SET + 1))
  else
    handle_run(room, href:sub(#M.RUN + 1))
  end
end

return M
