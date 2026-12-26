---@module 'tests.nvim.inbound_wait_spec'
-- A relay that understands `?wait=` keeps GET /events open: the poller has one request under way, and closes it when the
-- relay is another one or the session ends.

---@diagnostic disable: undefined-global, duplicate-set-field

local inbound = require("mdview.adapter.inbound_poll")
local http = require("mdview.adapter.relay_http")
local state = require("mdview.core.state")
local uv = vim.uv or vim.loop

describe("inbound_poll with a request held by the relay", function()
  local orig, asked

  before_each(function()
    orig = { get = http.get_async, server = state.get_server(), port = vim.g.mdview_server_port }
    asked = {}
    http.get_async = function(url, timeout_ms, cb)
      local one = { url = url, timeout_ms = timeout_ms, cb = cb, cancelled = false }
      asked[#asked + 1] = one
      return function()
        one.cancelled = true
      end
    end
    state.set_server({ spec = true })
    vim.g.mdview_server_port = 43562
  end)

  after_each(function()
    inbound.stop()
    http.get_async = orig.get
    state.set_server(orig.server)
    vim.g.mdview_server_port = orig.port
  end)

  it("asks to wait, and only once while that request is open", function()
    inbound._tick()
    inbound._tick()
    assert.are.equal(1, #asked)
    assert.truthy(asked[1].url:find("&wait=20000", 1, true))
    assert.is_true(asked[1].timeout_ms > 20000)
    asked[1].cb(0, { '{"tabs":1,"waited":true}' })
    inbound._tick()
    assert.are.equal(2, #asked)
  end)

  it("closes the open request for another relay and at the end of the session", function()
    inbound._tick()
    vim.g.mdview_server_port = 43563
    inbound._tick()
    assert.is_true(asked[1].cancelled)
    assert.are.equal(2, #asked)
    assert.truthy(asked[2].url:find("43563", 1, true))
    inbound.stop()
    assert.is_true(asked[2].cancelled)
  end)
end)

describe("relay_http.get_async", function()
  it("closes the connection on cancel and does not call back @network", function()
    local server, peer, closed = uv.new_tcp(), nil, false
    assert(server:bind("127.0.0.1", 0))
    server:listen(1, function()
      peer = uv.new_tcp()
      server:accept(peer)
      peer:read_start(function(_, data)
        closed = closed or data == nil
      end)
    end)
    local called = false
    local cancel = http.get_async(("http://127.0.0.1:%d/events"):format(server:getsockname().port), 5000, function()
      called = true
    end)
    assert.is_true(vim.wait(2000, function()
      return peer ~= nil
    end, 5))
    cancel()
    assert.is_true(vim.wait(2000, function()
      return closed
    end, 5))
    vim.wait(100)
    assert.is_false(called)
    peer:close()
    server:close()
  end)
end)
