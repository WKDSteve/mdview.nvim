---@module 'mdview.bindings.usrcmds.clickcursor'
-- Action behind :MDView clickcursor [on|off|toggle] — a click on the text of
-- the preview puts the Neovim cursor there.
--
-- Sets browser.click_sets_cursor in the shared config (so the next browser URL
-- carries ?clickcursor=1) and, if a session is running, pushes a live control
-- update.

local control = require("mdview.adapter.control")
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
    on = browser.click_sets_cursor ~= true
  else
    notify(("[mdview] clickcursor: expected one of: %s"):format(table.concat(M.actions, ", ")), vim.log.levels.WARN)
    return
  end

  browser.click_sets_cursor = on
  if on then
    require("mdview.core.features").check("click_cursor")
  end
  local label = on and "on" or "off"

  if state.get_server() then
    -- The inbound poll may not have been running (nothing else needed it).
    if on then
      pcall(require("mdview.adapter.inbound_poll").start)
    end
    control.send({ clickCursor = on })
    notify("[mdview] click in the preview moves the cursor: " .. label, vim.log.levels.INFO)
  else
    notify(
      "[mdview] click in the preview moves the cursor: " .. label .. " (applies on next :MDView start)",
      vim.log.levels.INFO
    )
  end
end

return M
