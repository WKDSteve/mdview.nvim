---@module 'mdview.bindings.usrcmds.refresh'
-- Action behind :MDView refresh — the same as the Sync button of the group bar:
-- re-read the files that changed on disk (never one with unsaved changes) and
-- push every document the previews show again. (`:MDView sync` is the scroll
-- sync, not this.)

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@return nil
function M.run()
  if not require("mdview.core.state").get_server() then
    notify("[mdview] no preview session running (:MDView start)", vim.log.levels.WARN)
    return
  end
  local reload = require("mdview.bindings.autocmds.auto_reload")
  local result = reload.sync_all()
  notify("[mdview] " .. reload.describe(result), #result.stale > 0 and vim.log.levels.WARN or vim.log.levels.INFO)
end

return M
