---@module 'tests.nvim.busy_spec'
-- "Neovim is busy" with a button (core/busy): the refused request is carried
-- out after one click that leaves the mode.

---@diagnostic disable: undefined-global, duplicate-set-field

local busy = require("mdview.core.busy")
local control = require("mdview.adapter.control")

describe("the busy message and its button", function()
  local saved_send, sent, ran

  before_each(function()
    saved_send = control.send
    sent = {}
    ran = 0
    control.send = function(fields, room)
      sent[#sent + 1] = vim.tbl_extend("force", { room = room }, fields)
      return true
    end
    busy._reset()
  end)

  after_each(function()
    control.send = saved_send
    busy._reset()
    vim.cmd("stopinsert")
  end)

  local function retry()
    ran = ran + 1
  end

  it("offers the button in visual, select, insert and operator-pending mode only", function()
    for _, mode in ipairs({ "v", "V", "\22", "s", "S", "\19", "i", "R", "no" }) do
      assert.is_true(busy.escapable(mode), mode)
    end
    for _, mode in ipairs({ "c", "t", "n", "r", "!" }) do
      assert.is_false(busy.escapable(mode), mode)
    end
  end)

  it("says it is busy, with the button where leaving the mode loses nothing", function()
    busy.notice("room", "v", "open it once Neovim is back in Normal mode", retry)
    assert.are.equal("Neovim is busy (v): open it once Neovim is back in Normal mode", sent[1].notice)
    assert.are.equal("warn", sent[1].noticeKind)
    assert.are.same({ id = "normal", label = "Escape to Normal mode" }, sent[1].noticeAction)
    busy.notice("room", "c", "open it", retry)
    assert.is_nil(sent[2].noticeAction)
    busy.act("room")
    assert.are.equal(0, ran) -- the command-line request was not remembered
  end)

  it("leaves the mode and does the request once", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two" })
    vim.cmd("normal! V")
    assert.are.equal("V", vim.api.nvim_get_mode().mode)
    busy.notice("room", "V", "open it", retry)
    busy.act("room")
    assert.are.equal("n", vim.api.nvim_get_mode().mode)
    assert.are.equal(1, ran)
    busy.act("room")
    assert.are.equal(1, ran)
    assert.is_truthy(sent[#sent].notice:find("expired", 1, true))
  end)

  it("does nothing after the time is up", function()
    busy.notice("room", "v", "open it", retry)
    local saved_timeout = busy.TIMEOUT_MS
    busy.TIMEOUT_MS = -1
    busy.act("room")
    busy.TIMEOUT_MS = saved_timeout
    assert.are.equal(0, ran)
    assert.is_truthy(sent[#sent].notice:find("expired", 1, true))
  end)

  it("a newer request replaces the remembered one", function()
    local first, second = 0, 0
    busy.notice("room", "v", "open it", function()
      first = first + 1
    end)
    busy.notice("room", "v", "close it", function()
      second = second + 1
    end)
    vim.cmd("normal! v")
    busy.act("room")
    assert.are.same({ 0, 1 }, { first, second })
  end)

  it("tells when Neovim is still busy afterwards", function()
    busy.notice("room", "v", "open it", retry)
    local saved_mode = vim.api.nvim_get_mode
    vim.api.nvim_get_mode = function()
      return { mode = "c", blocking = false }
    end
    busy.act("room")
    vim.api.nvim_get_mode = saved_mode
    assert.are.equal(0, ran)
    assert.is_truthy(sent[#sent].notice:find("still busy", 1, true))
  end)
end)
