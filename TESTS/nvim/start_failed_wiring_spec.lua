---@module 'tests.nvim.start_failed_wiring_spec'
-- `:MDView start` spawns the relay first and wires the session after it. When the wiring raises (Neovim 0.13 did, for
-- the removed event BufModifiedSet), nobody owned the relay any more: `:MDView stop` knew no server, and the process
-- outlived Neovim. A start that fails takes its relay down again and still reports the error.

---@diagnostic disable: undefined-global, duplicate-set-field

local start = require("mdview.bindings.usrcmds.start")
local autocmds = require("mdview.bindings.autocmds")
local config = require("mdview.config")
local runner = require("mdview.adapter.runner")
local session = require("mdview.core.session")
local shared = require("mdview.adapter.shared_relay")
local state = require("mdview.core.state")
local ws_client = require("mdview.adapter.ws_client")

describe(":MDView start whose session wiring raises", function()
  local orig = {}
  local proc, stopped, torn_down, detached

  before_each(function()
    orig = {
      attach = autocmds.attach,
      teardown = autocmds.teardown,
      ensure = state.ensure_proc_started,
      stop_server = runner.stop_server,
      enabled = shared.enabled,
      discover = shared.discover,
      detach = shared.detach,
      port = config.defaults.server_port,
      global_port = vim.g.mdview_server_port,
      token = state.get_token(),
    }
    proc, stopped, torn_down, detached = { handle = {}, pid = 0 }, {}, 0, 0
    autocmds.attach = function()
      error("Invalid 'event': 'Removed'", 0)
    end
    autocmds.teardown = function()
      torn_down = torn_down + 1
    end
    state.ensure_proc_started = function()
      return proc, nil
    end
    runner.stop_server = function(p)
      stopped[#stopped + 1] = p
    end
    shared.enabled = function()
      return false
    end
  end)

  after_each(function()
    autocmds.attach, autocmds.teardown = orig.attach, orig.teardown
    state.ensure_proc_started, runner.stop_server = orig.ensure, orig.stop_server
    shared.enabled, shared.discover, shared.detach = orig.enabled, orig.discover, orig.detach
    config.defaults.server_port = orig.port
    vim.g.mdview_server_port = orig.global_port
    state.set_token(orig.token)
    state.set_server(nil)
    shared._reset()
    ws_client.reset_ready()
    session.shutdown()
  end)

  it("stops the relay it spawned and passes the error on", function()
    local ok, err = pcall(start.run, {})
    assert.is_false(ok)
    assert.are.equal("Invalid 'event': 'Removed'", err)
    assert.are.equal(1, #stopped)
    assert.are.equal(proc, stopped[1])
    assert.are.equal(1, torn_down)
    assert.is_nil(state.get_server())
    assert.is_false(state.is_attached())
  end)

  it("gives a one-run port= back", function()
    config.defaults.server_port = 43219
    pcall(start.run, { "port=8080" })
    assert.are.equal(43219, config.defaults.server_port)
  end)

  it("leaves a shared relay another instance runs: it detaches and stops nothing", function()
    shared.enabled = function()
      return true
    end
    shared.discover = function()
      return { port = 1, token = "spec-token", status = {} }
    end
    shared.detach = function()
      detached = detached + 1
    end
    local ok = pcall(start.run, {})
    assert.is_false(ok)
    assert.are.equal(1, detached)
    for _, p in ipairs(stopped) do
      assert.is_nil(p.handle, "a process of another instance was stopped")
    end
    assert.is_false(ws_client._ready)
  end)
end)
