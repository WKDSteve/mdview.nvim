---@module 'tests.nvim.click_cursor_spec'
-- A click in the preview puts the cursor at that line and column of the
-- document the tab shows, also when no window shows it; switched off, nothing
-- moves.

---@diagnostic disable: undefined-global, duplicate-set-field

local normalize = require("mdview.helper.normalize")
local inbound = require("mdview.adapter.inbound_poll")
local live = require("mdview.bindings.autocmds.live_push")
local bcfg = require("mdview.config.browser")

local function make(name)
  local b = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(b, name)
  vim.api.nvim_buf_call(b, function()
    vim.cmd("noautocmd setlocal filetype=markdown")
  end)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, { "# Title", "some words here", "end" })
  return b
end

local shown = make("mdview_spec_click_shown.md")
local other = make("mdview_spec_click_other.md")
local KEY = assert(normalize.path(vim.api.nvim_buf_get_name(shown)))

local function cursor()
  return vim.api.nvim_win_get_cursor(0)
end

describe("a click in the preview moves the cursor", function()
  local before

  before_each(function()
    before = bcfg.defaults.click_sets_cursor
    bcfg.defaults.click_sets_cursor = true
    live._last_doc[KEY] = KEY
    vim.api.nvim_set_current_buf(shown)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
  end)

  after_each(function()
    bcfg.defaults.click_sets_cursor = before
    live._last_doc[KEY] = nil
  end)

  it("goes to the line and byte column", function()
    inbound._handle_cursor(KEY, 2, 5)
    assert.are.same({ 2, 5 }, cursor())
  end)

  it("shows the document when no window does", function()
    vim.api.nvim_set_current_buf(other)
    inbound._handle_cursor(KEY, 3, 1)
    assert.are.equal(shown, vim.api.nvim_get_current_buf())
    assert.are.same({ 3, 1 }, cursor())
  end)

  it("clamps a position past the end", function()
    inbound._handle_cursor(KEY, 99, 0)
    assert.are.same({ 3, 0 }, cursor())
  end)

  it("moves nothing when switched off or for a room it never showed", function()
    bcfg.defaults.click_sets_cursor = false
    inbound._handle_cursor(KEY, 2, 5)
    bcfg.defaults.click_sets_cursor = true
    inbound._handle_cursor("nowhere.md", 2, 5)
    assert.are.same({ 1, 0 }, cursor())
  end)

  it("arrives through the events of a tick", function()
    inbound._dispatch({ cursor = { key = KEY, line = 2, col = 5 } })
    assert.are.same({ 2, 5 }, cursor())
  end)
end)
