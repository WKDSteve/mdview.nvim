---@module 'mdview.bindings.usrcmds.diagnose'
-- Action behind :MDView diagnose [path] — writes a full diagnostics report to
-- a file and opens it, so the state of every component can be handed off for
-- debugging.

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@param path string|nil
---@param opts mdview.WriteReport.Opts|nil
function M.run(path, opts)
  require("mdview.diagnostics").run(path, opts, function(report, err, cancelled)
    if not report then
      notify("[mdview] diagnostics not written: " .. tostring(err), vim.log.levels[cancelled and "INFO" or "ERROR"])
      return
    end
    notify("[mdview] diagnostics written to " .. report, vim.log.levels.INFO)
    -- open it so the user sees it immediately and can copy/hand it over
    pcall(require("lib.nvim.buffer.open_literal"), report, { cmd = "tabedit" })
  end)
end

return M
