---@module 'mdview.bindings.usrcmds.images'
-- Action behind :MDView images [inline|collapsed|off|toggle] — how the preview
-- shows images: in place, as their alt text with a button that opens them, or
-- as alt text only.
--
-- Sets browser.images in the shared config (so the next browser URL carries
-- ?images=) and, if a session is running, pushes a live control update.
-- "toggle" goes through the three modes in turn.

local control = require("mdview.adapter.control")
local state = require("mdview.core.state")

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@type string[]
M.modes = { "inline", "collapsed", "off" }

---@type string[]
M.actions = { "inline", "collapsed", "off", "toggle" }

--- The mode after `mode` (an unknown one counts as the default).
---@param mode any
---@return string
local function after(mode)
  for i, name in ipairs(M.modes) do
    if name == mode then
      return M.modes[i % #M.modes + 1]
    end
  end
  return M.modes[2]
end

---@param action string|nil
---@return nil
function M.run(action)
  local browser = require("mdview.config.browser").defaults
  action = action and vim.trim(action):lower() or ""

  local mode
  if action == "" or action == "toggle" then
    mode = after(browser.images)
  elseif vim.tbl_contains(M.modes, action) then
    mode = action
  else
    notify(("[mdview] images: expected one of: %s"):format(table.concat(M.actions, ", ")), vim.log.levels.WARN)
    return
  end

  ---@cast mode "inline"|"collapsed"|"off"
  browser.images = mode
  require("mdview.core.features").check("images")

  if state.get_server() and control.send({ images = mode }) then
    notify("[mdview] preview images: " .. mode, vim.log.levels.INFO)
  else
    notify("[mdview] preview images: " .. mode .. " (applies on next :MDView start)", vim.log.levels.INFO)
  end
end

return M
