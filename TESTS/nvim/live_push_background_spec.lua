---@module 'tests.nvim.live_push_background_spec'
-- With `browser.behavior = "reuse"` the one preview tab shows the document in
-- front. An edit that waited for the throttle, or a `:wa`, reaches buffers the
-- person is not in: they must not take the tab over.

---@diagnostic disable: undefined-global, duplicate-set-field

local live = require("mdview.bindings.autocmds.live_push")
local autocmds = require("mdview.bindings.autocmds")
local normalize = require("mdview.helper.normalize")
local state = require("mdview.core.state")
local ws = require("mdview.adapter.ws_client")
local defaults = require("mdview.config").defaults

local GROUP = "MdviewLivePushBackgroundSpec"

describe("live_push of a buffer that is not in front (reuse)", function()
  local saved, dir, a, b, room, sent

  local function md(name)
    local file = dir .. "/" .. name
    vim.fn.writefile({ name }, file)
    local buf = vim.fn.bufadd(file)
    vim.fn.bufload(buf)
    vim.bo[buf].buflisted = true
    vim.bo[buf].filetype = "markdown"
    return buf
  end

  local function path_of(buf)
    return normalize.path(vim.api.nvim_buf_get_name(buf))
  end

  local function settle(ms)
    vim.wait(ms, function()
      return false
    end, 10)
  end

  before_each(function()
    saved = {
      wait_ready = ws.wait_ready,
      send_content = ws.send_content,
      send_doc = ws.send_doc,
      ms = defaults.live_push_throttle_ms,
      behavior = defaults.browser.behavior,
      key = state.get_preview_key(),
      buf = vim.api.nvim_get_current_buf(),
    }
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    a, b = md("a.md"), md("b.md")
    room, sent = path_of(b), {}
    ws.wait_ready = function(cb)
      cb(true)
    end
    ws.send_content = function(key, lines)
      sent[#sent + 1] = { key, table.concat(lines, "\n") }
    end
    ws.send_doc = function() end
    defaults.live_push_throttle_ms = 60
    defaults.browser.behavior = "reuse"
    pcall(autocmds.teardown)
    state.set_preview_key(room)
    live.attach(vim.api.nvim_create_augroup(GROUP, { clear = true }))
  end)

  after_each(function()
    live._cancel_pending()
    pcall(vim.api.nvim_del_augroup_by_name, GROUP)
    ws.wait_ready, ws.send_content, ws.send_doc = saved.wait_ready, saved.send_content, saved.send_doc
    defaults.live_push_throttle_ms, defaults.browser.behavior = saved.ms, saved.behavior
    state.set_preview_key(saved.key)
    live._last_doc = {}
    vim.api.nvim_set_current_buf(saved.buf)
    for _, buf in ipairs({ a, b }) do
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
    vim.fn.delete(dir, "rf")
  end)

  --- b.md is in front and in the tab.
  local function show_b()
    vim.api.nvim_set_current_buf(b)
    live.push_buffer_changes(b)
    assert.are.equal(path_of(b), live.shown_document(room))
    sent = {}
  end

  it(":wa keeps the tab on the document in front", function()
    show_b()
    vim.api.nvim_buf_set_lines(a, 0, -1, false, { "a, changed" })
    vim.cmd("silent wa")
    settle(50)
    assert.are.same({ "a, changed" }, vim.fn.readfile(vim.api.nvim_buf_get_name(a)))
    assert.are.same({}, sent)
    assert.are.equal(path_of(b), live.shown_document(room))
  end)

  it("an edit that waited for the throttle does not come back after a switch", function()
    vim.api.nvim_set_current_buf(a)
    live.push_buffer_changes(a)
    local changed = vim.api.nvim_get_autocmds({ group = GROUP, event = "TextChanged" })[1].callback
    changed({ buf = a, event = "TextChanged" })
    changed({ buf = a, event = "TextChanged" }) -- waits for the window to end
    show_b()
    settle(200)
    assert.are.same({}, sent)
    assert.are.equal(path_of(b), live.shown_document(room))
  end)

  it("a save of the buffer in front still takes the tab", function()
    show_b()
    vim.api.nvim_set_current_buf(a)
    vim.api.nvim_buf_set_lines(a, 0, -1, false, { "a, changed" })
    vim.cmd("silent write")
    settle(50)
    assert.are.same({ { room, "a, changed" } }, sent)
    assert.are.equal(path_of(a), live.shown_document(room))
  end)

  it("a background save still updates the tab that shows it", function()
    show_b()
    vim.api.nvim_set_current_buf(a)
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { "b, changed" })
    vim.cmd("silent wa")
    settle(50)
    assert.are.same({ { room, "b, changed" } }, sent)
  end)
end)
