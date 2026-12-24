---@module 'tests.nvim.relay_exit_spec'
-- A relay that ends on its own (a crash, a kill from outside) ends the session
-- with it: `:MDView start` then spawns a new one instead of opening a tab on the
-- dead port. The spawn is a stand-in; the spec calls the exit callback itself.

---@diagnostic disable: undefined-global, duplicate-set-field

local autocmds = require("mdview.bindings.autocmds")
local orphan = require("mdview.core.orphan_tab")
local runner = require("mdview.adapter.runner")
local shared = require("mdview.adapter.shared_relay")
local state = require("mdview.core.state")
local ws = require("mdview.adapter.ws_client")

describe("a relay that exits on its own", function()
  local saved, exits, closes, remembered

  before_each(function()
    saved = {
      spawn = vim.uv.spawn,
      notify = vim.notify,
      send_close = ws.send_close,
      remember = orphan.remember,
      enabled = shared.enabled,
      proc = state.get_proc(),
      server = state.get_server(),
      token = state.get_token(),
      port = vim.g.mdview_server_port,
    }
    exits, closes, remembered = {}, 0, {}
    pcall(autocmds.teardown)
    vim.uv.spawn = function(_, _, on_exit)
      exits[#exits + 1] = on_exit
      return {
        is_closing = function()
          return false
        end,
        close = function() end,
      },
        999999999
    end
    vim.notify = function() end
    ws.send_close = function()
      closes = closes + 1
    end
    orphan.remember = function(token, port)
      remembered[#remembered + 1] = { token, port }
    end
    shared.enabled = function()
      return false
    end
    state.set_proc(nil)
    state.set_token("spec-token")
  end)

  after_each(function()
    vim.uv.spawn, vim.notify, ws.send_close = saved.spawn, saved.notify, saved.send_close
    orphan.remember, shared.enabled = saved.remember, saved.enabled
    state.set_proc(saved.proc)
    state.set_server(saved.server)
    state.set_token(saved.token)
    state.set_attached(false)
    state.set_preview_key(nil)
    ws.reset_ready()
    vim.g.mdview_server_port = saved.port
  end)

  local function session()
    local proc = assert(runner.start_server("mdview-server", {}, vim.fn.getcwd()))
    state.set_server(proc)
    state.set_attached(true)
    state.set_preview_key("/doc.md")
    ws._ready = true
    vim.g.mdview_server_port = 43219
    return proc
  end

  local function settle()
    vim.wait(50, function()
      return false
    end, 5)
  end

  it("ends the session, without asking the dead relay to close the tab", function()
    session()
    exits[1](2, 0)
    settle()
    assert.is_nil(state.get_server())
    assert.is_nil(state.get_proc())
    assert.is_false(state.is_attached())
    assert.is_nil(state.get_preview_key())
    assert.is_false(ws._ready)
    assert.are.equal(0, closes)
    assert.are.same({ { "spec-token", 43219 } }, remembered)
  end)

  it("leaves a session alone that no longer runs on it", function()
    session()
    local other = { handle = {}, pid = 0 }
    state.set_server(other)
    exits[1](0, 0)
    settle()
    assert.are.equal(other, state.get_server())
    assert.is_true(state.is_attached())
  end)
end)
