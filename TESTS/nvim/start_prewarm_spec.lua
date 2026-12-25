---@module 'tests.nvim.start_prewarm_spec'
-- `:MDView start` used to spawn the relay on the editor thread as its first act. On Windows the first launch of a
-- binary blocks there until the real-time protection has looked at the file (2 s measured, 33 s in the telemetry of a
-- machine with an EDR). The start now launches the binary once on a thread of its own and spawns it afterwards.
-- `nvim -h` stands in for the relay: it ends at once, as `mdview-server -h` does.

---@diagnostic disable: undefined-global, duplicate-set-field

local autocmds = require("mdview.bindings.autocmds")
local config = require("mdview.config")
local prewarm = require("mdview.adapter.prewarm")
local server_args = require("mdview.adapter.server_args")
local session = require("mdview.core.session")
local shared = require("mdview.adapter.shared_relay")
local start = require("mdview.bindings.usrcmds.start")
local state = require("mdview.core.state")
local stop = require("mdview.bindings.usrcmds.stop")
local runner = require("mdview.adapter.runner")
local ws_client = require("mdview.adapter.ws_client")

local LAUNCHER = "mdview.bindings.usrcmds.start.server.launcher"

describe(":MDView start and the first launch of the relay", function()
  local orig = {}
  local spawns, launched, shown, place

  before_each(function()
    orig = {
      attach = autocmds.attach,
      teardown = autocmds.teardown,
      ensure = state.ensure_proc_started,
      stop_server = runner.stop_server,
      resolve = server_args.resolve_binary,
      enabled = shared.enabled,
      wanted = prewarm._wanted,
      launcher = package.loaded[LAUNCHER],
      port = config.defaults.server_port,
      global_port = vim.g.mdview_server_port,
    }
    spawns, launched = {}, 0
    autocmds.attach = function() end
    autocmds.teardown = function() end
    state.ensure_proc_started = function()
      spawns[#spawns + 1] = config.defaults.server_port
      return { handle = {}, pid = 0 }, nil
    end
    runner.stop_server = function() end
    server_args.resolve_binary = function()
      return vim.v.progpath
    end
    shared.enabled = function()
      return false
    end
    package.loaded[LAUNCHER] = {
      start = function(opts)
        launched, shown, place = launched + 1, opts.bufnr, opts.asked
      end,
    }
    prewarm._wanted = true
  end)

  after_each(function()
    prewarm.cancel()
    vim.wait(200)
    autocmds.attach, autocmds.teardown = orig.attach, orig.teardown
    state.ensure_proc_started, runner.stop_server = orig.ensure, orig.stop_server
    server_args.resolve_binary, shared.enabled = orig.resolve, orig.enabled
    prewarm._wanted = orig.wanted
    package.loaded[LAUNCHER] = orig.launcher
    config.defaults.server_port = orig.port
    vim.g.mdview_server_port = orig.global_port
    state.set_server(nil)
    state.set_attached(false)
    state.set_preview_key(nil)
    shared._reset()
    ws_client.reset_ready()
    session.shutdown()
  end)

  local function settled()
    assert.is_true(vim.wait(5000, function()
      return not prewarm.pending() and #spawns > 0
    end, 10))
    vim.wait(100)
  end

  it("returns before the relay is spawned, and spawns it after the warm-up", function()
    start.run({})
    assert.are.equal(0, #spawns)
    assert.is_true(prewarm.pending())
    settled()
    assert.are.equal(1, #spawns)
    assert.is_not_nil(state.get_server())
    assert.is_true(state.is_attached())
  end)

  it("previews the buffer it was given in, not the one entered during the warm-up", function()
    local asked, other = vim.api.nvim_get_current_buf(), vim.api.nvim_create_buf(true, false)
    start.run({})
    vim.api.nvim_win_set_buf(0, other)
    settled()
    vim.api.nvim_win_set_buf(0, asked)
    vim.api.nvim_buf_delete(other, { force = true })
    assert.are.equal(asked, shown)
  end)

  it("hands on the window it was given in, not the one entered during the warm-up", function()
    local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    start.run({})
    vim.cmd("new")
    settled()
    vim.cmd("bwipeout!")
    assert.are.same({ win = win, buf = buf }, place)
  end)

  it("keeps a one-run port= for the spawn that comes later", function()
    config.defaults.server_port = 43219
    start.run({ "port=8080" })
    settled()
    assert.are.same({ 8080 }, spawns)
    assert.are.equal(43219, config.defaults.server_port)
  end)

  it("starts only once when :MDView start is repeated while it waits", function()
    start.run({})
    start.run({})
    settled()
    assert.are.equal(1, #spawns)
  end)

  it("does not go on after :MDView stop, and gives the port back", function()
    config.defaults.server_port = 43219
    start.run({ "port=8080" })
    stop.stop(false)
    vim.wait(500)
    assert.is_false(prewarm.pending())
    assert.are.equal(0, #spawns)
    assert.are.equal(0, launched)
    assert.is_nil(state.get_server())
    assert.are.equal(43219, config.defaults.server_port)
  end)

  it("gives the port back when the relay cannot be spawned", function()
    config.defaults.server_port = 43219
    state.ensure_proc_started = function()
      return nil, "no such file"
    end
    start.run({ "port=8080" }, { sync = true })
    assert.is_nil(state.get_server())
    assert.are.equal(43219, config.defaults.server_port)
  end)

  it("spawns at once for a caller that needs the session when the call returns", function()
    start.run({}, { sync = true })
    assert.are.equal(1, #spawns)
  end)

  it("goes on when there is no binary to warm up", function()
    server_args.resolve_binary = function()
      return nil
    end
    start.run({})
    settled()
    assert.are.equal(1, #spawns)
  end)

  it("keeps the editor's loop running while the warm-up waits", function()
    local done
    prewarm.run(vim.v.progpath, function(ok)
      done = ok
    end)
    assert.is_nil(done)
    assert.is_true(vim.wait(5000, function()
      return done ~= nil
    end, 10))
    assert.is_true(done)
  end)
end)
