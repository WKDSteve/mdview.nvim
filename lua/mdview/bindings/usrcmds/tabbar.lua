---@module 'mdview.bindings.usrcmds.tabbar'
-- Action behind :MDView tabbar [on|off|toggle] — a bar of the Neovim tabs at
-- the top of the preview; a click there switches Neovim to that tab.
--
-- Sets browser.tab_bar in the shared config (so the next browser URL carries
-- ?tabbar=1) and, if a session is running, pushes the list (or removes the
-- bar) live.

local state = require("mdview.core.state")

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@type string[]
M.actions = { "on", "off", "toggle" }

---@param action string|nil
---@return nil
function M.run(action)
  local browser = require("mdview.config.browser").defaults
  action = action and vim.trim(action):lower() or ""

  local on
  if action == "on" then
    on = true
  elseif action == "off" then
    on = false
  elseif action == "toggle" or action == "" then
    on = browser.tab_bar ~= true
  else
    notify(("[mdview] tabbar: expected one of: %s"):format(table.concat(M.actions, ", ")), vim.log.levels.WARN)
    return
  end

  browser.tab_bar = on
  if on then
    require("mdview.core.features").check("tab_bar")
  end
  local label = on and "on" or "off"

  local exp = require("mdview.config").defaults.experimental or {}
  local hint = ""
  if on and exp.click_navigate ~= true then
    hint = " (the bar shows the tabs, but clicks need experimental.click_navigate)"
  end

  if state.get_server() then
    local tab_bar = require("mdview.core.tab_bar")
    if on then
      -- The inbound poll may not have been running (nothing else needed it).
      pcall(require("mdview.adapter.inbound_poll").start)
      tab_bar.push()
    else
      tab_bar.clear()
    end
    notify("[mdview] tab bar in the preview: " .. label .. hint, vim.log.levels.INFO)
  else
    notify(
      "[mdview] tab bar in the preview: " .. label .. " (applies on next :MDView start)" .. hint,
      vim.log.levels.INFO
    )
  end
end

return M
