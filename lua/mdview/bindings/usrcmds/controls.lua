---@module 'mdview.bindings.usrcmds.controls'
-- Action behind :MDView controls [on|off|toggle] — show the preview with its
-- controls around the document (side bars, outline, status bar, options), or
-- plain. The same as "Show all controls" in the page.
--
-- Sets browser.controls in the shared config (so the next browser URL carries
-- ?controls=1) and, if a session is running, tells the open tabs.

local state = require("mdview.core.state")

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@type string[]
M.actions = { "on", "off", "toggle" }

---@param action string|nil
---@return nil
function M.run(action)
  local browser = require("mdview.config.browser").defaults
  action = action and vim.trim(action):lower() or "toggle"

  local on
  if action == "on" then
    on = true
  elseif action == "off" then
    on = false
  elseif action == "toggle" or action == "" then
    on = browser.controls ~= true
  else
    notify(("[mdview] controls: expected one of: %s"):format(table.concat(M.actions, ", ")), vim.log.levels.WARN)
    return
  end

  browser.controls = on
  local label = on and "with all controls" or "plain"
  if state.get_server() then
    if on then
      require("mdview.core.features").check("controls")
    end
    require("mdview.adapter.control").broadcast({ controls = on })
    notify("[mdview] preview: " .. label, vim.log.levels.INFO)
  else
    notify("[mdview] preview: " .. label .. " (applies on next :MDView start)", vim.log.levels.INFO)
  end
end

return M
