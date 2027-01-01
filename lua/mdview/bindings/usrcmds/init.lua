---@module 'mdview.bindings.usrcmds'
--- Registers the unified :MDView <subcommand> user command via
--- lib.nvim.bindings.usercmd.composer — one route tree drives dispatch, <Tab>
--- completion, and (via composer.document()) a Markdown command reference, so
--- the formerly-separate :MDViewX commands can't drift out of sync with their
--- own docs. See docs/commands.md for the hand-written reference.
---
--- All user commands are registered once at setup() and never torn down —
--- they are the plugin's permanent command surface (like every other Neovim
--- plugin's :Commands), not something to attach/detach per preview session.
--- Only autocommands (mdview.bindings.autocmds) have a real attach/detach
--- lifecycle, since those genuinely need to stop firing once a session ends.

local composer = require("lib.nvim.bindings.usercmd.composer")

local start = require("mdview.bindings.usrcmds.start")
local stop = require("mdview.bindings.usrcmds.stop")
local standalone = require("mdview.bindings.usrcmds.standalone")
local open = require("mdview.bindings.usrcmds.open")
local toggle = require("mdview.bindings.usrcmds.toggle")
local show_weblogs = require("mdview.bindings.usrcmds.show_weblogs")
local preview_tab = require("mdview.bindings.usrcmds.preview_tab")
local diagnose = require("mdview.bindings.usrcmds.diagnose")
local theme = require("mdview.bindings.usrcmds.theme")
local log = require("mdview.bindings.usrcmds.log")
local file_log = require("mdview.bindings.usrcmds.file_log")
local cursor = require("mdview.bindings.usrcmds.cursor")
local sync = require("mdview.bindings.usrcmds.sync")
local refresh = require("mdview.bindings.usrcmds.refresh")
local zoom = require("mdview.bindings.usrcmds.zoom")
local reveal = require("mdview.bindings.usrcmds.reveal")
local source = require("mdview.bindings.usrcmds.source")
local images = require("mdview.bindings.usrcmds.images")
local breadcrumbs = require("mdview.bindings.usrcmds.breadcrumbs")
local overlay = require("mdview.bindings.usrcmds.overlay")
local blanklines = require("mdview.bindings.usrcmds.blanklines")
local controls = require("mdview.bindings.usrcmds.controls")
local selection = require("mdview.bindings.usrcmds.selection")
local paragraph = require("mdview.bindings.usrcmds.paragraph")
local edit = require("mdview.bindings.usrcmds.edit")
local clickcursor = require("mdview.bindings.usrcmds.clickcursor")
local tabbar = require("mdview.bindings.usrcmds.tabbar")
local write = require("mdview.bindings.usrcmds.write")
local spotlight = require("mdview.bindings.usrcmds.spotlight")
local pin = require("mdview.bindings.usrcmds.pin")
local lang = require("mdview.bindings.usrcmds.lang")
local views = require("mdview.core.views")

local M = {}

--- `log <level>` routes, one per known level (trace|debug|info|warn|error),
--- generated from log.LEVELS so the route list can't drift from the filter it
--- drives.
---@internal
---@return Lib.UserCmd.Composer.Route[]
local function log_level_routes()
  local routes = {}
  for name, level in pairs(log.LEVELS) do
    routes[#routes + 1] = {
      path = { "log", name },
      desc = ("Show the internal log ring, filtered to %s and above"):format(name:upper()),
      run = function()
        log.show_ring(level)
      end,
    }
  end
  table.sort(routes, function(a, b)
    return a.path[2] < b.path[2]
  end)
  return routes
end

-- Exposed for testing, same convention as start/init.lua's
-- M._parse_start_args: otherwise only reachable through the full M.attach(),
-- which registers a real :MDView user command as a side effect.
M._log_level_routes = log_level_routes

--- One line per overlay for the option float (the cheatsheet on the command
--- line), taken from the overlay manifest so a new overlay needs no second
--- entry here.
---@internal
---@return table<string, string>
local function overlay_enum_desc()
  local out = {}
  for name, spec in pairs(overlay.known) do
    out[name] = (spec.desc:gsub("^%l", string.upper))
  end
  return out
end

--- Tell the tabs that show the settings (core/settings) what a command changed.
--- The module is loaded by the first tab that asks for them.
---@return nil
function M.settings_changed()
  local settings = package.loaded["mdview.core.settings"]
  if settings then
    settings.changed()
  end
end

---@return nil
function M.attach()
  local routes = {
    {
      path = { "start" },
      desc = "Start the relay and open the preview for the current buffer (or the given file)",
      run = function(ctx)
        start.run(ctx.rest)
      end,
    },

    {
      path = { "stop" },
      desc = "Stop the relay, detach autocommands, and (in isolated mode) close the browser",
      run = function()
        stop.run()
      end,
    },

    {
      path = { "toggle" },
      desc = "Start if stopped, stop if running",
      run = function(ctx)
        toggle.run(ctx.rest)
      end,
    },

    -- A preview that OUTLIVES this instance: the relay watches the file on
    -- disk itself, with no Neovim in the chain, so `:qa` doesn't take it
    -- down. Previews the file as saved (no unsaved-buffer push, no scroll
    -- sync — nothing tracks a cursor). See docs/standalone.md.
    {
      path = { "standalone" },
      args = { { name = "file", type = "PATH", optional = true } },
      flags = {
        {
          name = "no-browser",
          bool = true,
          desc = "Do not open a browser tab; the URL is shown in a notification",
        },
        { name = "theme", desc = "Theme of this preview only (a theme name, nvim or nvim:<colorscheme>)" },
      },
      desc = "Preview via the relay's own file watcher, with no Neovim in the chain",
      run = function(ctx)
        standalone.run(ctx.args.file, ctx.flags["no-browser"], ctx.flags.theme)
      end,
    },

    {
      path = { "view" },
      args = {
        {
          name = "name",
          type = "STRING",
          values = views.names(),
          desc = "Which built-in view to show",
        },
      },
      desc = "Preview a built-in view: the tasks dashboard or the last test run",
      run = function(ctx)
        views.open(ctx.args.name)
      end,
    },

    {
      path = { "open" },
      desc = "Re-open a browser tab against the already-running session",
      run = function()
        open.run()
      end,
    },

    {
      path = { "weblogs" },
      desc = "Show the relay's captured stdout, including [client] browser-side diagnostics",
      run = function()
        show_weblogs.run()
      end,
    },

    {
      path = { "preview-tab" },
      desc = "Toggle the in-Neovim tab preview (works standalone, no server needed)",
      run = function()
        preview_tab.run()
      end,
    },

    {
      path = { "diagnose" },
      bang = true,
      args = { { name = "path", type = "PATH", optional = true, greedy = true } },
      desc = "Write a full component-state diagnostics report to a file and open it",
      run = function(ctx)
        diagnose.run(ctx.args.path, { force = ctx.bang, ask = true })
      end,
    },

    {
      path = { "theme" },
      args = {
        {
          name = "name",
          type = "STRING",
          optional = true,
          values = theme.completion,
          desc = "Preview theme (-light/-dark), nvim or nvim:<colorscheme>",
        },
      },
      desc = "Switch the preview theme (optionally -light/-dark); no argument reports the current theme",
      run = function(ctx)
        theme.run(ctx.args.name)
      end,
    },

    {
      path = { "log" },
      desc = "Show the internal log ring",
      run = function()
        log.show_ring(nil)
      end,
    },
    {
      path = { "log", "export" },
      bang = true,
      args = { { name = "path", type = "PATH", optional = true, greedy = true } },
      desc = "Write the internal log ring to a file (default: stdpath log)",
      run = function(ctx)
        log.export_ring(ctx.args.path, { force = ctx.bang, ask = true })
      end,
    },

    {
      path = { "file-log" },
      desc = "Toggle persistent file logging, then report the state",
      run = function()
        file_log.toggle()
      end,
    },
    {
      path = { "file-log", "on" },
      args = { { name = "path", type = "PATH", optional = true } },
      desc = "Enable persistent file logging (optionally set its path)",
      run = function(ctx)
        file_log.on(ctx.args.path)
      end,
    },
    {
      path = { "file-log", "off" },
      desc = "Disable persistent file logging",
      run = function()
        file_log.off()
      end,
    },
    {
      path = { "file-log", "toggle" },
      desc = "Toggle persistent file logging, then report the state",
      run = function()
        file_log.toggle()
      end,
    },
    {
      path = { "file-log", "status" },
      desc = "Report persistent file logging state without changing anything",
      run = function()
        file_log.status()
      end,
    },
    {
      path = { "file-log", "path" },
      args = { { name = "value", type = "PATH", optional = true } },
      desc = "Set the file log path (or `default` to reset it); omit to report the current path",
      run = function(ctx)
        file_log.path(ctx.args.value)
      end,
    },

    -- Live preview controls: each pushes a control update to the open tab
    -- (no reload) and records the choice for the next start.
    {
      path = { "cursor" },
      args = {
        {
          name = "mode",
          type = "STRING",
          optional = true,
          values = cursor.modes,
          enum_desc = {
            line = "Line marker in the left gutter (default)",
            caret = "Exact caret at the cursor column",
            block = "Box over the character under the cursor",
            section = "Spotlight the current heading section, dim the rest",
            off = "No cursor marker",
            toggle = "Flip the section spotlight on and off",
          },
        },
      },
      desc = "Set the Neovim-cursor marker in the preview (line|caret|block|section|off|toggle — toggle flips section on/off)",
      run = function(ctx)
        cursor.run(ctx.args.mode)
      end,
    },

    {
      path = { "refresh" },
      desc = "Re-read files changed on disk and push every previewed document again (the Sync button)",
      run = function()
        refresh.run()
      end,
    },

    {
      path = { "paragraph" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = paragraph.actions,
          desc = "Highlight the block under the cursor in the preview (no argument toggles)",
        },
      },
      desc = "Tint the paragraph/list/table/code block the cursor is in, in the preview, or stop; no argument toggles",
      run = function(ctx)
        paragraph.run(ctx.args.action)
      end,
    },

    {
      path = { "selection" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = selection.actions,
          desc = "Mirror the visual selection into the preview (no argument toggles)",
        },
      },
      desc = "Mirror the visual selection (v/V/CTRL-V) into the preview, or stop mirroring; no argument toggles",
      run = function(ctx)
        selection.run(ctx.args.action)
      end,
    },

    {
      path = { "edit" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = edit.actions,
          desc = "Edit blocks in the preview and write them back (no argument toggles)",
        },
      },
      desc = "Click a block in the preview to edit its source lines, or stop; no argument toggles",
      run = function(ctx)
        edit.run(ctx.args.action)
      end,
    },

    -- Caret + block editing as one switch; starts the preview when none
    -- runs, and never stops it (off/toggle only switch the two back off).
    {
      path = { "write" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = write.actions,
          desc = "Cursor caret and block editing together (no argument toggles)",
          enum_desc = {
            on = "Caret + block editing on; starts the preview if none runs",
            off = "Both off; the preview keeps running",
            toggle = "Off when both are on, otherwise on",
          },
        },
      },
      desc = "Switch cursor caret and block editing together, starting the preview if needed; no argument toggles",
      run = function(ctx)
        write.run(ctx.args.action)
      end,
    },

    {
      path = { "spotlight" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = spotlight.actions,
          desc = "Mirror spotlight.nvim highlights into the preview (no argument toggles)",
        },
      },
      desc = "Mirror spotlight.nvim's highlights into the preview, or stop mirroring; no argument toggles",
      run = function(ctx)
        spotlight.run(ctx.args.action)
      end,
    },

    {
      path = { "pin" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = pin.actions,
          desc = "Hold the preview on its current document (no argument toggles)",
          enum_desc = { status = "Report whether the preview is pinned" },
        },
      },
      desc = "Hold the preview on the current document instead of following the active buffer; no argument toggles",
      run = function(ctx)
        pin.run(ctx.args.action)
      end,
    },

    {
      path = { "lang" },
      args = {
        {
          name = "code",
          type = "STRING",
          optional = true,
          values = lang.values,
          desc = "Language code, off, refresh, or open / close / tabs for tabs of other languages",
        },
        {
          name = "tab",
          type = "STRING",
          optional = true,
          values = lang.codes,
          desc = "With open / close: the language of the tab (close also takes all)",
        },
      },
      desc = "Show the preview in another language (<code> | off | refresh | open <code> | close <code>|all | tabs); no argument reports the state",
      run = function(ctx)
        lang.run(ctx.args.code, ctx.args.tab)
      end,
    },

    {
      path = { "sync" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = sync.actions,
          enum_desc = {
            pause = "Stop scrolling the preview and moving its cursor marker",
            resume = "Follow the Neovim cursor again",
          },
        },
      },
      desc = "Pause/resume the nvim->browser scroll sync; no argument reports the state",
      run = function(ctx)
        sync.run(ctx.args.action)
      end,
    },

    {
      path = { "zoom" },
      args = {
        {
          name = "step",
          type = "STRING",
          optional = true,
          values = zoom.actions,
          desc = "+ or - by 10%, reset to 100%, or a factor (1.5) / percent (150)",
        },
      },
      desc = "Adjust the preview font-size zoom (+ | - | reset | <factor>)",
      run = function(ctx)
        zoom.run(ctx.args.step)
      end,
    },

    {
      path = { "reveal" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = reveal.actions,
          desc = "Reveal the blurred private blocks in the preview, or hide them",
        },
      },
      desc = "Reveal/hide all private (```private) blocks in the preview",
      run = function(ctx)
        reveal.run(ctx.args.action)
      end,
    },

    {
      path = { "source" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = source.actions,
          desc = "Show the Markdown source (on), the rendered view (off), or switch",
        },
      },
      desc = "Switch the preview between the rendered view and the Markdown source",
      run = function(ctx)
        source.run(ctx.args.action)
      end,
    },

    {
      path = { "clickcursor" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = clickcursor.actions,
          desc = "Let a click in the preview move the cursor, or not",
        },
      },
      desc = "A click in the preview puts the cursor there, or stop; no argument toggles",
      run = function(ctx)
        clickcursor.run(ctx.args.action)
      end,
    },

    {
      path = { "tabbar" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = tabbar.actions,
          desc = "Show the bar of Neovim tabs in the preview, or not",
        },
      },
      desc = "A bar of the Neovim tabs at the top of the preview; a click switches tabs. No argument toggles",
      run = function(ctx)
        tabbar.run(ctx.args.action)
      end,
    },

    {
      path = { "bufferbar" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = tabbar.actions,
          desc = "Show the bar of Neovim buffers in the preview, or not",
        },
      },
      desc = "A bar of the listed Neovim buffers at the top of the preview; a click shows that buffer. No argument toggles",
      run = function(ctx)
        tabbar.run(ctx.args.action, "bufferbar")
      end,
    },

    {
      path = { "groupbar" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = tabbar.actions,
          desc = "Show the bar of Neovim tabs with their buffers in the preview, or not",
        },
      },
      desc = "A bar of the Neovim tabs, each with its buffers, at the top of the preview; a click switches to that tab and buffer. No argument toggles",
      run = function(ctx)
        tabbar.run(ctx.args.action, "groupbar")
      end,
    },

    {
      path = { "images" },
      args = {
        {
          name = "mode",
          type = "STRING",
          optional = true,
          values = images.actions,
          desc = "Show images inline, collapsed to their alt text, or not at all",
        },
      },
      desc = "Show images inline, collapsed or not at all; no argument toggles",
      run = function(ctx)
        images.run(ctx.args.mode)
      end,
    },

    {
      path = { "overlay" },
      args = {
        {
          name = "name",
          type = "STRING",
          optional = true,
          values = overlay.names(),
          enum_desc = overlay_enum_desc(),
        },
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = { "on", "off", "toggle" },
          desc = "Show or hide the overlay (default: toggle)",
        },
      },
      desc = "Toggle a preview overlay (floating TOC, …); no name lists them",
      run = function(ctx)
        overlay.run(ctx.args.name, ctx.args.action)
      end,
    },
    {
      path = { "overlay", "list" },
      desc = "List the known preview overlays and whether each is on",
      run = function()
        overlay.list()
      end,
    },

    {
      path = { "blanklines" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = blanklines.actions,
          desc = "Show every blank line as extra space; off collapses them (default)",
        },
      },
      desc = "Show every blank line as extra space, or collapse them (CommonMark default); no argument toggles",
      run = function(ctx)
        blanklines.run(ctx.args.action)
      end,
    },

    {
      path = { "controls" },
      args = {
        {
          name = "action",
          type = "STRING",
          optional = true,
          values = controls.actions,
          desc = "Show the controls around the document, or the plain preview",
        },
      },
      desc = "Show side bars, outline, status bar and options around the preview, or not; no argument toggles",
      run = function(ctx)
        controls.run(ctx.args.action)
      end,
    },

    {
      path = { "breadcrumbs" },
      desc = "Show the session breadcrumbs (document + heading over time)",
      run = function()
        breadcrumbs.show()
      end,
    },
    {
      path = { "breadcrumbs", "export" },
      bang = true,
      args = { { name = "path", type = "PATH", optional = true, greedy = true } },
      desc = "Write the session breadcrumbs outline to a file (default: stdpath log)",
      run = function(ctx)
        breadcrumbs.export(ctx.args.path, { force = ctx.bang, ask = true })
      end,
    },
    {
      path = { "breadcrumbs", "clear" },
      desc = "Discard the recorded session breadcrumbs",
      run = function()
        breadcrumbs.clear()
      end,
    },
  }

  vim.list_extend(routes, log_level_routes())

  -- A tab that shows the settings follows what a command changed.
  for _, route in ipairs(routes) do
    local run = route.run
    route.run = function(ctx)
      run(ctx)
      M.settings_changed()
    end
  end

  composer.verb("MDView", {
    desc = "mdview.nvim commands",
    routes = routes,
  })
end

return M
