---@module 'tests.nvim.browser_exit_spec'
-- `browser.stop_on_browser_exit`: closing the isolated browser ends the session.
-- Only the browser of the running session does: the one `:MDView stop` closed
-- exits a moment later, and by then the next session may run. The browser is a
-- stand-in; the spec calls its exit callback itself.

---@diagnostic disable: undefined-global, duplicate-set-field

local autocmds = require("mdview.bindings.autocmds")
local browser = require("mdview.adapter.browser")
local browser_cfg = require("mdview.config.browser")
local control = require("mdview.adapter.control")
local launcher = require("mdview.bindings.usrcmds.start.server.launcher")
local live = require("mdview.bindings.autocmds.live_push")
local orphan = require("mdview.core.orphan_tab")
local runner = require("mdview.adapter.runner")
local shared = require("mdview.adapter.shared_relay")
local state = require("mdview.core.state")
local stop = require("mdview.bindings.usrcmds.stop")
local ws = require("mdview.adapter.ws_client")

describe("the exit of an isolated browser", function()
  local undo, opened, buf, prev_buf

  local function swap(tbl, key, value)
    local old = tbl[key]
    undo[#undo + 1] = function()
      tbl[key] = old
    end
    tbl[key] = value
  end

  local function settle()
    vim.wait(50, function()
      return false
    end, 5)
  end

  --- What a start leaves behind, with a server that needs no process.
  local function session()
    state.set_server({ spec = true })
    state.set_attached(true)
  end

  before_each(function()
    undo, opened = {}, {}
    pcall(autocmds.teardown)
    swap(browser_cfg.defaults, "open_mode", "isolated")
    swap(browser_cfg.defaults, "stop_on_browser_exit", true)
    swap(browser_cfg.defaults, "browser_autoclose", true)
    swap(browser_cfg.defaults, "require_display", false)
    swap(browser, "open", function(_, opts)
      opened[#opened + 1] = opts
      return { job_id = 100 + #opened }
    end)
    swap(browser, "close", function()
      return true
    end)
    swap(control, "await_tab", function() end)
    swap(live, "push_buffer_changes", function() end)
    swap(autocmds, "attach", function() end)
    swap(orphan, "claim", function(_, _, _, done)
      done(false)
    end)
    swap(runner, "stop_server", function() end)
    swap(shared, "is_attached", function()
      return false
    end)
    swap(ws, "send_close", function() end)
    swap(ws, "wait_ready", function(cb)
      cb(true)
    end)
    swap(vim, "notify", function() end)
    swap(vim.g, "mdview_server_port", vim.g.mdview_server_port)
    local proc, server, token = state.get_proc(), state.get_server(), state.get_token()
    undo[#undo + 1] = function()
      state.set_proc(proc)
      state.set_server(server)
      state.set_token(token)
      state.set_browser(nil)
      state.set_attached(false)
      state.set_preview_key(nil)
    end
    state.set_proc({
      handle = {
        is_closing = function()
          return false
        end,
      },
    })
    state.set_token("spec-token")
    prev_buf = vim.api.nvim_get_current_buf()
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. ".md")
    vim.api.nvim_set_current_buf(buf)
  end)

  after_each(function()
    settle()
    for i = #undo, 1, -1 do
      undo[i]()
    end
    vim.api.nvim_set_current_buf(prev_buf)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  local openers = {
    [":MDView start"] = function()
      launcher.start({ browser_autostart = true })
      settle()
    end,
    [":MDView open"] = function()
      session()
      assert.is_true(require("mdview").open())
    end,
  }

  for name, open in pairs(openers) do
    it("ends the session it belongs to (" .. name .. ")", function()
      open()
      assert.are.equal(1, #opened)
      opened[1].on_exit(101, 0)
      settle()
      assert.is_false(state.is_attached())
      assert.is_nil(state.get_server())
    end)

    it("does not end the session started after a stop (" .. name .. ")", function()
      open()
      stop.stop()
      session()
      opened[1].on_exit(101, 0)
      settle()
      assert.is_true(state.is_attached())
      assert.is_truthy(state.get_server())
    end)
  end

  it("has no part in a preview in a Neovim tab, which gets the window the start was asked in", function()
    local config, preview_tab = require("mdview.config"), require("mdview.adapter.preview_tab")
    local got
    swap(config.defaults, "open_preview_tab", true)
    swap(preview_tab, "open", function(...)
      got = { ... }
      return true
    end)
    local asked = preview_tab.asked_here()
    launcher.start({ browser_autostart = true, bufnr = buf, asked = asked })
    settle()
    assert.are.same({ buf, asked }, got)
    assert.are.equal(0, #opened)
  end)

  it("of an older window leaves the preview alone", function()
    openers[":MDView open"]()
    openers[":MDView open"]()
    opened[1].on_exit(101, 0)
    settle()
    assert.is_true(state.is_attached())
    opened[2].on_exit(102, 0)
    settle()
    assert.is_false(state.is_attached())
  end)
end)
