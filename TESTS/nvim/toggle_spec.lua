---@module 'tests.nvim.toggle_spec'
-- Verifies inbound_poll._handle_toggle flips the GFM task-list checkbox on the
-- given source line of the buffer showing a key, and leaves non-checkbox lines
-- alone. This is the :MDView start path (the relay queues the toggle, Neovim
-- edits its own buffer); standalone applies toggles in the relay instead.

---@diagnostic disable: undefined-global

local inbound = require("mdview.adapter.inbound_poll")
local normalize = require("mdview.helper.normalize")

local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(buf, "mdview_spec_toggle.md")
vim.bo[buf].filetype = "markdown" -- only buffers mdview previews are written to
vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
  "# Tasks",
  "",
  "- [ ] alpha",
  "- [x] beta",
  "  * [ ] nested",
  "plain paragraph",
})
vim.api.nvim_set_current_buf(buf)

local KEY = assert(normalize.path(vim.api.nvim_buf_get_name(buf)), "the fixture buffer has a name")

-- The room of the tab holds this document: what a push of it records (and what
-- the write-back handlers trust, not the request). The transport is stubbed so
-- the pushes a write-back triggers do not spawn real `curl` jobs.
local live = require("mdview.bindings.autocmds.live_push")
local ws = require("mdview.adapter.ws_client")
local ws_orig = { content = ws.send_content, doc = ws.send_doc, control = ws.send_control }

local function line(n)
  return vim.api.nvim_buf_get_lines(buf, n - 1, n, false)[1]
end

describe("inbound_poll._handle_toggle", function()
  before_each(function()
    live._last_doc[KEY] = KEY
    ---@diagnostic disable-next-line: duplicate-set-field
    ws.send_content = function() end
    ---@diagnostic disable-next-line: duplicate-set-field
    ws.send_doc = function() end
    ---@diagnostic disable-next-line: duplicate-set-field
    ws.send_control = function() end
  end)

  after_each(function()
    live._last_doc[KEY] = nil
    ws.send_content, ws.send_doc, ws.send_control = ws_orig.content, ws_orig.doc, ws_orig.control
  end)

  it("checks an unchecked box on the given line", function()
    inbound._handle_toggle(KEY, 3, true)
    assert.are.equal("- [x] alpha", line(3))
  end)

  it("unchecks a checked box", function()
    inbound._handle_toggle(KEY, 4, false)
    assert.are.equal("- [ ] beta", line(4))
  end)

  it("preserves indentation and bullet style", function()
    inbound._handle_toggle(KEY, 5, true)
    assert.are.equal("  * [x] nested", line(5))
  end)

  it("leaves a non-checkbox line untouched", function()
    inbound._handle_toggle(KEY, 6, true)
    assert.are.equal("plain paragraph", line(6))
  end)

  it("is a no-op when already in the requested state", function()
    inbound._handle_toggle(KEY, 3, true) -- already [x] from the first test
    assert.are.equal("- [x] alpha", line(3))
  end)

  it("ignores an out-of-range line", function()
    inbound._handle_toggle(KEY, 999, true)
    assert.are.equal(6, vim.api.nvim_buf_line_count(buf))
  end)

  it("ignores an unknown key (no matching buffer)", function()
    inbound._handle_toggle("no/such/file.md", 3, false)
    -- line 3 unchanged by the unknown-key call
    assert.are.equal("- [x] alpha", line(3))
  end)
end)

-- The same cases as `markerCases` in native/server/internal/source/toggle_test.go:
-- the relay and Neovim must accept the same lines. { line, checked, result },
-- result false = refused.
local CASES = {
  { "1. [ ] a", true, "1. [x] a" },
  { "1) [ ] a", true, "1) [x] a" },
  { "007. [x] a", false, "007. [ ] a" },
  { "123456789. [ ] a", true, "123456789. [x] a" },
  { "> - [ ] a", true, "> - [x] a" },
  { ">- [ ] a", true, ">- [x] a" },
  { "> > 1) [x] a", false, "> > 1) [ ] a" },
  { "  >\t> * [X] a", false, "  >\t> * [ ] a" },
  { "\t+ [ ] a", true, "\t+ [x] a" },
  { "-\t[ ] a", true, "-\t[x] a" },
  { "1.  [ ] a", true, "1.  [x] a" },
  { "- [ ]", true, "- [x]" },
  { "1. [ ] Äpfel – [ ] Größe", true, "1. [x] Äpfel – [ ] Größe" },
  { "> - [ ] a\r", true, "> - [x] a\r" },
  { "1. [x] a\r", false, "1. [ ] a\r" },
  { "1234567890. [ ] a", true, false },
  { "1.[ ] a", true, false },
  { "-[ ] a", true, false },
  { "1 [ ] a", true, false },
  { "a. [ ] a", true, false },
  { "[ ] a", true, false },
  { "> [ ] a", true, false },
  { "- a [ ] b", true, false },
  { "1. a [ ] b", true, false },
  { "- [] a", true, false },
  { "- [y] a", true, false },
  { "- [  ] a", true, false },
  { "- 1. [ ] a", true, false },
  { "- - [ ] a", true, false },
  { "- > [ ] a", true, false },
  { "\f- [ ] a", true, false },
  { "-\v[ ] a", true, false },
  { "\194\160- [ ] a", true, false },
  { "- [ ]\ta", true, "- [x]\ta" },
  { "1. [ ](url)", true, false },
  { "1. [x]: /u", false, false },
  { "> - [ ]a", true, false },
  { "1. a", true, false },
  { "> quoted", true, false },
}

describe("inbound_poll._handle_toggle, parity with the relay", function()
  local display = require("mdview.core.display")
  local active_orig = display.active

  before_each(function()
    live._last_doc[KEY] = KEY
    ws.send_content = function() end
    ws.send_doc = function() end
    ws.send_control = function() end
  end)

  after_each(function()
    live._last_doc[KEY] = nil
    display.active = active_orig
    ws.send_content, ws.send_doc, ws.send_control = ws_orig.content, ws_orig.doc, ws_orig.control
  end)

  local function set(text)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { text })
  end

  for _, case in ipairs(CASES) do
    local text, checked, result = case[1], case[2], case[3]
    it((result and "toggles " or "refuses ") .. vim.inspect(text), function()
      set(text)
      inbound._handle_toggle(KEY, 1, checked)
      assert.are.equal(result or text, line(1))
    end)
  end

  -- what the browser sends along: the line as rendered, without its "\\r"
  it("accepts the rendered line for a tick and an immediate untick", function()
    for _, text in ipairs({ "1. [ ] a", "> - [ ] a" }) do
      set(text)
      inbound._handle_toggle(KEY, 1, true, KEY, text)
      assert.are_not.equal(text, line(1))
      inbound._handle_toggle(KEY, 1, false, KEY, text)
      assert.are.equal(text, line(1))
    end
  end)

  it("under a display language compares the markers in front of the box", function()
    display.active = function()
      return true
    end
    set("> 2. [ ] zweite")
    inbound._handle_toggle(KEY, 1, true, KEY, "> 1. [ ] first")
    assert.are.equal("> 2. [ ] zweite", line(1))
    inbound._handle_toggle(KEY, 1, true, KEY, "> 2. [ ] second")
    assert.are.equal("> 2. [x] zweite", line(1))
  end)
end)
