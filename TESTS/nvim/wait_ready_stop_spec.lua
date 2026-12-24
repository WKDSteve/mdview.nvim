---@module 'tests.nvim.wait_ready_stop_spec'
-- Whoever waits for a relay waits for that one: once `:MDView stop` ended it, a
-- waiter is neither answered by the next relay (the launcher then opened a
-- second tab) nor told that the stopped relay does not respond.

---@diagnostic disable: undefined-global, duplicate-set-field

local relay_http = require("mdview.adapter.relay_http")
local ws = require("mdview.adapter.ws_client")

describe("ws_client.wait_ready across a stop", function()
  local saved, asked, said, answered

  before_each(function()
    saved = { relay_http.get_async, vim.notify, vim.api.nvim_echo, vim.g.mdview_server_port }
    asked, said, answered = {}, {}, {}
    relay_http.get_async = function(_, _, cb)
      asked[#asked + 1] = cb
    end
    vim.notify = function(msg)
      said[#said + 1] = msg
    end
    vim.api.nvim_echo = function(chunks)
      said[#said + 1] = chunks[1][1]
    end
    vim.g.mdview_server_port = 43219
    ws.reset_ready()
  end)

  after_each(function()
    ws.reset_ready()
    relay_http.get_async, vim.notify, vim.api.nvim_echo, vim.g.mdview_server_port = unpack(saved, 1, 4)
  end)

  local function wait_as(who, timeout_ms)
    ws.wait_ready(function(ok)
      answered[#answered + 1] = { who, ok }
    end, timeout_ms)
  end

  local function settle(ms)
    vim.wait(ms, function()
      return false
    end, 10)
  end

  it("the next relay answers its own waiters only", function()
    wait_as("first session", 5000)
    ws.reset_ready()
    wait_as("second session", 5000)
    assert.are.equal(2, #asked, "the second session did not start a poll of its own")
    asked[2](0)
    assert.are.same({ { "second session", true } }, answered)
  end)

  it("a late answer of the stopped relay does not make the next one ready", function()
    wait_as("first session", 5000)
    ws.reset_ready()
    wait_as("second session", 5000)
    asked[1](0)
    assert.is_false(ws._ready)
    assert.are.same({}, answered)
  end)

  it("reports no timeout for a relay that was stopped", function()
    wait_as("first session", 50)
    ws.reset_ready()
    settle(100)
    asked[1](7)
    settle(400)
    assert.are.same({}, said)
    assert.are.same({}, answered)
    assert.are.equal(1, #asked, "still polling a stopped relay")
  end)

  it("a poll that was between two requests ends with the stop", function()
    wait_as("first session", 5000)
    asked[1](7) -- the next request follows after health_poll_ms
    ws.reset_ready()
    settle(500)
    assert.are.equal(1, #asked, "still polling a stopped relay")
  end)
end)
