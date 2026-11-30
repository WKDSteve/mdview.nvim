---@module 'tests.nvim.scroll_sync_trailing_spec'
-- The cursor ping is throttled (browser.scroll_sync_throttle_ms), and a move inside the window used to be dropped
-- with nothing sent after it: after `j j k` in quick succession, or a held `j`, the band in the browser stayed on a
-- line the cursor had left until the next move (found by the sheet mdview.spotlight-mirror). The last position of a
-- burst is sent when the window ends; a cursor the reverse scroll moved meanwhile is not echoed back.
---@diagnostic disable: undefined-global
local ws = require("mdview.adapter.ws_client")
local state = require("mdview.core.state")
local scroll_sync = require("mdview.bindings.autocmds.scroll_sync")
local bcfg = require("mdview.config.browser")

local sent = {}
local orig = ws.send_scroll
---@diagnostic disable-next-line: duplicate-set-field
ws.send_scroll = function(_, line)
  sent[#sent + 1] = line
end
teardown(function()
  ws.send_scroll = orig
end)

describe("scroll_sync: the last cursor position of a quick burst", function()
  local group = vim.api.nvim_create_augroup("mdview_spec_scroll_trailing", { clear = true })
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. "_trailing.md")
  vim.api.nvim_set_option_value("filetype", "markdown", { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# one", "", "two", "three", "four", "five" })
  vim.api.nvim_set_current_buf(buf)
  state.set_preview_key(vim.api.nvim_buf_get_name(buf))
  bcfg.defaults.behavior = "reuse"
  bcfg.defaults.scroll_sync = true
  bcfg.defaults.scroll_sync_throttle_ms = 150
  scroll_sync.attach(group)

  local function move(line)
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
  end

  it("a move inside the throttle window is sent when the window ends", function()
    sent = {}
    move(3)
    move(4) -- inside the window
    move(5) -- inside the window: the last one
    assert.are.equal(3, sent[1])
    assert.is_true(
      vim.wait(600, function()
        return sent[#sent] == 5
      end, 10),
      "the band ends on the cursor's line: sent " .. vim.inspect(sent)
    )
    -- one send for the burst's end, not one per move
    assert.is_true(#sent <= 2, vim.inspect(sent))
  end)

  it("a lone move is sent at once and not again", function()
    vim.wait(300)
    sent = {}
    move(2)
    assert.are.same({ 2 }, sent)
    vim.wait(300)
    assert.are.same({ 2 }, sent)
  end)

  it("a burst whose buffer was left before the window ended sends nothing late", function()
    vim.wait(300)
    sent = {}
    move(3)
    move(5) -- inside the window
    -- Another Markdown buffer takes the window: its cursor is not the position of the first one.
    local other = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(other, vim.fn.tempname() .. "_other.md")
    vim.api.nvim_set_option_value("filetype", "markdown", { buf = other })
    vim.api.nvim_buf_set_lines(other, 0, -1, false, { "a", "b", "c", "d", "e", "f", "g", "h" })
    vim.api.nvim_set_current_buf(other)
    vim.api.nvim_win_set_cursor(0, { 8, 0 })
    vim.wait(400)
    assert.are.same({ 3 }, sent)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_delete(other, { force = true })
  end)
end)
