---@module 'tests.nvim.log_scratch_weblogs_spec'
-- `bufnr("mdview://log")` also matches "mdview://logs" (:MDView weblogs): :MDView log must not write into that one.

---@diagnostic disable: undefined-global

local usrcmd_log = require("mdview.bindings.usrcmds.log")
local ui_reset = require("TESTS.nvim.helpers.ui_reset")

before_each(ui_reset.snapshot)
after_each(ui_reset.restore)

describe("usrcmds.log next to the weblogs buffer", function()
  it("opens its own buffer and leaves mdview://logs alone", function()
    local weblogs = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(weblogs, "mdview://logs")
    vim.api.nvim_buf_set_lines(weblogs, 0, -1, false, { "relay line" })

    usrcmd_log.show_ring(nil)

    assert.are.equal("relay line", table.concat(vim.api.nvim_buf_get_lines(weblogs, 0, -1, false), "\n"))
    local shown = vim.api.nvim_get_current_buf()
    assert.is_true(shown ~= weblogs)
    assert.is_truthy(vim.api.nvim_buf_get_name(shown):match("mdview://log$"))
  end)
end)
