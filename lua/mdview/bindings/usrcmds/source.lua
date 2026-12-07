---@module 'mdview.bindings.usrcmds.source'
-- Action behind :MDView source [on|off|toggle] — switch the open preview between
-- the rendered document and its Markdown source. The choice lives in the tab
-- (its own button and Alt+Shift+S change it too, and it survives a reload), so
-- nothing is kept here: "toggle" is sent as such and the tab decides.

local control = require("mdview.adapter.control")
local state = require("mdview.core.state")

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@type string[]
M.actions = { "on", "off", "toggle" }

---@param action string|nil
---@return nil
function M.run(action)
  action = action and vim.trim(action):lower() or ""

  local value
  if action == "on" then
    value = true
  elseif action == "off" then
    value = false
  elseif action == "toggle" or action == "" then
    value = "toggle"
  else
    notify(("[mdview] source: expected one of: %s"):format(table.concat(M.actions, ", ")), vim.log.levels.WARN)
    return
  end

  if not state.get_server() then
    notify("[mdview] no preview session running", vim.log.levels.WARN)
    return
  end

  require("mdview.core.features").check("source")
  if not control.send({ sourceView = value }) then
    notify("[mdview] could not reach the preview tab", vim.log.levels.WARN)
  end
end

return M
