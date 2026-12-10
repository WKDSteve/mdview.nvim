---@module 'mdview.bindings.usrcmds.tabbar'
-- Actions behind :MDView tabbar|bufferbar|groupbar [on|off|toggle] — the bars
-- of Neovim tabs and buffers at the top of the preview (core/tab_bar); a click
-- there switches Neovim.
--
-- Sets browser.tab_bar / buffer_bar / group_bar in the shared config (so the
-- next browser URL carries ?tabbar=1) and, if a session is running, pushes the
-- lists (or removes the bar) live.

local state = require("mdview.core.state")

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@type string[]
M.actions = { "on", "off", "toggle" }

---@class mdview.BarCommand
---@field key string the browser config key
---@field field string the control field that carries it
---@field label string how messages name it

--- The bars by subcommand.
---@type table<string, mdview.BarCommand>
M.bars = {
  tabbar = { key = "tab_bar", field = "tabs", label = "tab bar" },
  bufferbar = { key = "buffer_bar", field = "buffers", label = "buffer bar" },
  groupbar = { key = "group_bar", field = "groups", label = "tab and buffer bar" },
}

---@param action string|nil
---@param which string|nil a key of M.bars (default "tabbar")
---@return nil
function M.run(action, which)
  local bar = M.bars[which or "tabbar"]
  if not bar then
    return
  end
  local browser = require("mdview.config.browser").defaults
  action = action and vim.trim(action):lower() or ""

  local on
  if action == "on" then
    on = true
  elseif action == "off" then
    on = false
  elseif action == "toggle" or action == "" then
    on = browser[bar.key] ~= true
  else
    notify(
      ("[mdview] %s: expected one of: %s"):format(which or "tabbar", table.concat(M.actions, ", ")),
      vim.log.levels.WARN
    )
    return
  end

  browser[bar.key] = on
  if on then
    require("mdview.core.features").check(bar.key)
  end
  local label = on and "on" or "off"

  local exp = require("mdview.config").defaults.experimental or {}
  local hint = ""
  if on and exp.click_navigate ~= true then
    hint = " (the bar shows the list, but clicks need experimental.click_navigate)"
  end

  local what = ("[mdview] %s in the preview: %s"):format(bar.label, label)
  if state.get_server() then
    local tab_bar = require("mdview.core.tab_bar")
    if on then
      -- The inbound poll may not have been running (nothing else needed it).
      pcall(require("mdview.adapter.inbound_poll").start)
      tab_bar.push()
    else
      tab_bar.clear(bar.field)
    end
    notify(what .. hint, vim.log.levels.INFO)
  else
    notify(what .. " (applies on next :MDView start)" .. hint, vim.log.levels.INFO)
  end
end

return M
