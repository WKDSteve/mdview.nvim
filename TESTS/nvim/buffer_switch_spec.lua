---@module 'tests.nvim.buffer_switch_spec'
-- Verifies live_push routing under each browser.behavior: "reuse" targets the
-- open tab's preview key, "new_tab"/"manual" target the buffer's own path, and
-- "reuse" with no open tab falls back to the buffer's path.

---@diagnostic disable: undefined-global

-- setup() is done once by the harness; specs adjust config directly.
local ws = require("mdview.adapter.ws_client")
local state = require("mdview.core.state")
local live = require("mdview.bindings.autocmds.live_push")
local bcfg = require("mdview.config.browser")
local normalize = require("mdview.helper.normalize")

-- Capture where content is routed. live_push calls send_content; stub it.
-- The stub lives from before_each to after_each, so every case has it and none
-- leaves it behind; without it live_push would spawn a real `curl -X POST` job.
local last_key
local orig, orig_doc = ws.send_content, ws.send_doc

local function make_md_buffer(name)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_set_option_value("filetype", "markdown", { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# doc", "body" })
  return buf
end

describe("live_push routing by browser.behavior", function()
  -- Use a plain relative name and derive the key nvim actually resolves it to
  -- (absolute + normalized), so the assertions hold on both Windows and Linux
  -- (where "C:/…" is not absolute and would get cwd-prefixed).
  local buf = make_md_buffer("mdview_spec_B.md")
  local B_key = normalize.path(vim.api.nvim_buf_get_name(buf))
  local PREVIEW_KEY = "some/other/preview/room.md"

  before_each(function()
    ---@diagnostic disable-next-line: duplicate-set-field
    ws.send_content = function(key)
      last_key = key
    end
    -- push_buffer_changes also announces the document (a second POST).
    ---@diagnostic disable-next-line: duplicate-set-field
    ws.send_doc = function() end
  end)

  after_each(function()
    ws.send_content = orig
    ws.send_doc = orig_doc
    state.set_preview_key(nil)
    bcfg.defaults.behavior = "reuse"
  end)

  it("reuse -> targets the open tab's preview key", function()
    state.set_preview_key(PREVIEW_KEY)
    bcfg.defaults.behavior = "reuse"
    last_key = nil
    live.push_buffer_changes(buf)
    assert.are.equal(PREVIEW_KEY, last_key)
  end)

  it("new_tab -> targets the buffer's own path", function()
    state.set_preview_key(PREVIEW_KEY)
    bcfg.defaults.behavior = "new_tab"
    last_key = nil
    live.push_buffer_changes(buf)
    assert.are.equal(B_key, last_key)
  end)

  it("manual -> targets the buffer's own path", function()
    bcfg.defaults.behavior = "manual"
    last_key = nil
    live.push_buffer_changes(buf)
    assert.are.equal(B_key, last_key)
  end)

  it("reuse with no open tab -> falls back to the buffer's path", function()
    state.set_preview_key(nil)
    bcfg.defaults.behavior = "reuse"
    last_key = nil
    live.push_buffer_changes(buf)
    assert.are.equal(B_key, last_key)
  end)
end)

describe("buffer_switch and a buffer loaded without being shown", function()
  local switch = require("mdview.bindings.autocmds.buffer_switch")
  local hub = require("mdview.bindings.autocmds.enter_hub")

  it("does not move the preview on bufload(), only on a real switch", function()
    local saved_resync, saved_server = switch.resync, state.get_server()
    local synced = {}
    switch.resync = function(buf)
      synced[#synced + 1] = buf
      return true
    end
    state.set_server({})
    switch.attach()
    local file = vim.fn.tempname() .. ".md"
    vim.fn.writefile({ "# unseen" }, file)
    vim.cmd.badd(vim.fn.fnameescape(file))
    local buf = vim.fn.bufnr(file)
    vim.fn.bufload(buf)
    local after_load = #synced
    vim.cmd.sbuffer(buf)
    local after_switch = #synced
    vim.cmd.close()
    hub.reset()
    switch.resync = saved_resync
    state.set_server(saved_server)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(file)
    assert.are.equal(0, after_load)
    assert.are.equal(1, after_switch)
  end)
end)
