---@module 'tests.nvim.relay_http_spec'
-- The requests that must finish before the caller goes on -- :MDView stop's
-- /close, the shared relay's /detach and its /attach probe on :MDView start --
-- go over a loopback TCP connection, not through a curl process.
--
-- With curl each of them was a process start on the editor thread: on Windows
-- 150-450 ms under load (testing perf 2026-11-21: /close 168-631 ms, /attach
-- 354-387 ms, /detach 308-448 ms), even with the relay answering in 2 ms.
--
-- The relay is a fixture: a TCP server of this Neovim on 127.0.0.1, port 0 (the
-- system picks one), answering like Go's net/http. Every process starter throws,
-- so a fallback to curl fails the case. The cases that connect carry the tag
-- @network (testing.nvim's process_net guard); the fixture binds 127.0.0.1 only.

---@diagnostic disable: undefined-global, duplicate-set-field

local uv = vim.uv or vim.loop

local function fresh(name)
  local saved = package.loaded[name]
  package.loaded[name] = nil
  local mod = require(name)
  package.loaded[name] = saved
  return mod
end

--- A one-request-per-connection HTTP fixture on 127.0.0.1. `answer(request)`
--- returns the raw response, or nil to never answer (the timeout case).
---@param answer fun(request: string): string|nil
---@return { port: integer, requests: string[], close: fun() }
local function fixture(answer)
  local server = assert(uv.new_tcp())
  assert(server:bind("127.0.0.1", 0))
  local requests = {}
  local clients = {}
  assert(server:listen(8, function(err)
    assert(not err, err)
    local client = assert(uv.new_tcp())
    clients[#clients + 1] = client
    server:accept(client)
    local got = ""
    client:read_start(function(read_err, data)
      if read_err or not data then
        return
      end
      got = got .. data
      if got:find("\r\n\r\n", 1, true) then
        requests[#requests + 1] = got
        local response = answer(got)
        if response then
          client:write(response, function()
            client:close()
          end)
        end
      end
    end)
  end))
  return {
    port = server:getsockname().port,
    requests = requests,
    close = function()
      for _, c in ipairs(clients) do
        if not c:is_closing() then
          c:close()
        end
      end
      server:close()
    end,
  }
end

local function ok_answer(body)
  return function()
    return "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\n" .. body
  end
end

--- Run `fn` with every process starter throwing and the session's token and port set.
---@param port integer
---@param fn fun()
local function without_processes(port, fn)
  local orig = {
    system = vim.fn.system,
    jobstart = vim.fn.jobstart,
    vsystem = vim.system,
    port = vim.g.mdview_server_port,
  }
  local state = require("mdview.core.state")
  local orig_token = state.get_token()
  local function no_process()
    error("a request that must finish first started a process (curl)")
  end
  vim.fn.system, vim.fn.jobstart, vim.system = no_process, no_process, no_process
  vim.g.mdview_server_port = port
  state.set_token("spec-token")

  local ok, err = pcall(fn)

  vim.fn.system, vim.fn.jobstart, vim.system = orig.system, orig.jobstart, orig.vsystem
  vim.g.mdview_server_port = orig.port
  state.set_token(orig_token)
  if not ok then
    error(err, 0)
  end
end

describe("relay_http.request_sync", function()
  it("sends one HTTP request to 127.0.0.1 and returns the body @network", function()
    local relay = fixture(ok_answer('{"shared":true}'))
    local body, err = require("mdview.adapter.relay_http").request_sync(relay.port, "GET", "/attach?token=t", 2000)
    relay.close()
    assert.is_nil(err)
    assert.are.equal('{"shared":true}', body)
    assert.are.equal(1, #relay.requests)
    assert(relay.requests[1]:find("^GET /attach%?token=t HTTP/1%.0\r\n"), relay.requests[1])
    assert(relay.requests[1]:find("\r\nHost: 127.0.0.1:" .. relay.port .. "\r\n", 1, true), relay.requests[1])
  end)

  it("returns nil and a reason when nothing answers in time @network", function()
    local relay = fixture(function()
      return nil
    end)
    local started = uv.hrtime()
    local body, err = require("mdview.adapter.relay_http").request_sync(relay.port, "POST", "/close?token=t", 150)
    local waited_ms = (uv.hrtime() - started) / 1e6
    relay.close()
    assert.is_nil(body)
    assert(err and err:find("timeout", 1, true), tostring(err))
    assert(waited_ms < 1000, "waited " .. waited_ms .. " ms")
  end)

  it("returns nil when the answer is no HTTP @network", function()
    local relay = fixture(function()
      return "garbage"
    end)
    local body, err = require("mdview.adapter.relay_http").request_sync(relay.port, "GET", "/health", 2000)
    relay.close()
    assert.is_nil(body)
    assert.are.equal("no HTTP answer", err)
  end)
end)

describe("the requests that must finish first start no process", function()
  it("ws_client.send_close posts /close to the relay and waits for it @network", function()
    local relay = fixture(ok_answer(""))
    without_processes(relay.port, function()
      fresh("mdview.adapter.ws_client").send_close()
    end)
    relay.close()
    assert.are.equal(1, #relay.requests, "the relay got no /close")
    assert(relay.requests[1]:find("^POST /close%?token=spec%-token HTTP/1%.0\r\n"), relay.requests[1])
  end)

  it("ws_client.send_close asks nothing while the relay has not announced its port", function()
    without_processes(43219, function()
      vim.g.mdview_server_port = nil
      local relay_http = require("mdview.adapter.relay_http")
      local orig = relay_http.request_sync
      local asked = 0
      relay_http.request_sync = function()
        asked = asked + 1
      end
      fresh("mdview.adapter.ws_client").send_close()
      relay_http.request_sync = orig
      assert.are.equal(0, asked)
    end)
  end)

  it("shared_relay.detach posts /detach with this instance's id @network", function()
    local relay = fixture(ok_answer(""))
    without_processes(relay.port, function()
      local shared = fresh("mdview.adapter.shared_relay")
      shared._attached = true
      shared.detach()
    end)
    relay.close()
    assert.are.equal(1, #relay.requests, "the relay got no /detach")
    assert(relay.requests[1]:find("^POST /detach%?token=spec%-token&client="), relay.requests[1])
  end)

  it("shared_relay.discover probes /attach and attaches to the answering relay @network", function()
    local shared = fresh("mdview.adapter.shared_relay")
    local relay = fixture(ok_answer(vim.json.encode({ shared = true, protocol = shared.PROTOCOL, tabs = {} })))
    local info, why
    without_processes(relay.port, function()
      shared.read_discovery = function()
        return { port = relay.port, token = "spec-token" }
      end
      info, why = shared.discover()
    end)
    relay.close()
    assert(info, "no relay found: " .. tostring(why))
    assert.are.equal(relay.port, info.port)
    assert(relay.requests[1]:find("^GET /attach%?token=spec%-token&client="), relay.requests[1])
  end)
end)

describe("the on-demand reports ask /health without a process", function()
  --- Run `fn` with a session that looks running.
  local function with_running_session(fn)
    local state = require("mdview.core.state")
    local prev = state.get_proc()
    state.set_proc({ handle = {
      is_closing = function()
        return false
      end,
    } })
    local ok, err = pcall(fn)
    state.set_proc(prev)
    if not ok then
      error(err, 0)
    end
  end

  it(":checkhealth mdview reports the relay healthy @network", function()
    local relay = fixture(ok_answer("ok\n"))
    local oks = {}
    without_processes(relay.port, function()
      with_running_session(function()
        local orig_ok, orig_warn = vim.health.ok, vim.health.warn
        vim.health.ok = function(msg)
          oks[#oks + 1] = msg
        end
        vim.health.warn = function() end
        package.loaded["mdview.health"] = nil
        local fine, err = pcall(require("mdview.health").check)
        package.loaded["mdview.health"] = nil
        vim.health.ok, vim.health.warn = orig_ok, orig_warn
        assert(fine, err)
      end)
    end)
    relay.close()
    local want = ("relay running on port %d and healthy (GET /health = ok)"):format(relay.port)
    assert(vim.tbl_contains(oks, want), "expected '" .. want .. "' in " .. vim.inspect(oks))
    assert.are.equal(1, #relay.requests)
  end)

  it(":MDView diagnose reports the /health answer @network", function()
    local relay = fixture(ok_answer("ok\n"))
    local lines
    without_processes(relay.port, function()
      with_running_session(function()
        lines = require("mdview.diagnostics").collect()
      end)
    end)
    relay.close()
    local found = false
    for _, l in ipairs(lines) do
      if l:find("GET /health", 1, true) and l:find("ok", 1, true) and not l:find("(", 1, true) then
        found = true
      end
    end
    assert(found, "no 'GET /health ... ok' line in " .. vim.inspect(lines))
    assert.are.equal(1, #relay.requests)
  end)
end)

describe("relay_http.post_async", function()
  local relay_http = fresh("mdview.adapter.relay_http")

  local function post(url, body, timeout_ms)
    local got
    relay_http.post_async(url, body, timeout_ms or 2000, function(code, out, err)
      got = { code = code, out = out, err = err, fast = vim.in_fast_event() }
    end)
    assert.is_nil(got, "the call must not wait for the answer")
    vim.wait(5000, function()
      return got ~= nil
    end, 5)
    assert.is_table(got, "no callback")
    assert.is_false(got.fast, "the callback runs on the main loop")
    return got
  end

  it("@network sends the whole body and hands back the answer's lines", function()
    local body = string.rep("x", 200000) .. "END"
    local seen = ""
    local server = assert(uv.new_tcp())
    assert(server:bind("127.0.0.1", 0))
    local client
    server:listen(1, function()
      client = assert(uv.new_tcp())
      server:accept(client)
      client:read_start(function(_, data)
        seen = seen .. (data or "")
        if seen:sub(-3) == "END" then
          client:write("HTTP/1.0 409 Conflict\r\nContent-Length: 6\r\n\r\nstale\n", function()
            client:close()
          end)
        end
      end)
    end)
    local got = post(("http://127.0.0.1:%d/update?key=k&token=t"):format(server:getsockname().port), body)
    server:close()
    assert.are.equal(0, got.code)
    assert.are.same({ "stale" }, got.out)
    assert.is_truthy(seen:find("^POST /update%?key=k&token=t HTTP/1%.0\r\n"))
    assert.is_truthy(seen:find("Content-Length: " .. #body, 1, true))
    assert.are.equal(body, seen:sub(-#body))
  end)

  it("@network reports a silent relay after the limit and a closed port at once", function()
    local f = fixture(function()
      return nil
    end)
    local silent = post(("http://127.0.0.1:%d/update"):format(f.port), "a", 100)
    f.close()
    assert.are.equal(relay_http.E_TIMEOUT, silent.code)
    local closed = post("http://127.0.0.1:1/update", "a")
    assert.are.equal(relay_http.E_CONNECT, closed.code)
    assert.is_truthy(closed.err[1])
  end)

  it("refuses any host but the loopback address, and keeps the token out of the reason", function()
    for _, url in ipairs({ "http://192.0.2.1:80/update?key=k&token=sekret", "http://[::1]:80/update?token=sekret" }) do
      local got = post(url, "a", 100)
      assert.are.equal(relay_http.E_URL, got.code)
      assert.is_nil(got.err[1]:find("sekret", 1, true))
    end
  end)

  it("@network get_async asks with a GET and no body", function()
    local f = fixture(ok_answer('{"a":1}'))
    local got
    relay_http.get_async(("http://127.0.0.1:%d/events?token=t"):format(f.port), 2000, function(code, out)
      got = { code = code, out = out }
    end)
    vim.wait(5000, function()
      return got ~= nil
    end, 5)
    f.close()
    assert.are.equal(0, got.code)
    assert.are.same({ '{"a":1}' }, got.out)
    assert.is_truthy(f.requests[1]:find("^GET /events%?token=t HTTP/1%.0\r\n"))
    assert.is_nil(f.requests[1]:find("Content-Length", 1, true))
  end)

  it("@network the polls start no process", function()
    local relay = require("mdview.adapter.relay_http")
    local ws = fresh("mdview.adapter.ws_client")
    local f = fixture(ok_answer('{"tabs":["room.md"]}'))
    local state = require("mdview.core.state")
    local saved = { jobstart = vim.fn.jobstart, system = vim.system, port = vim.g.mdview_server_port }
    local token = state.get_token()
    vim.fn.jobstart = function()
      error("a process was started")
    end
    vim.system = vim.fn.jobstart
    vim.g.mdview_server_port = f.port
    state.set_token("t")
    local rooms, ready
    local ok, err = pcall(function()
      assert.is_function(relay.get_async)
      ws.tab_rooms(function(r)
        rooms = r or false
      end)
      ws.wait_ready(function(r)
        ready = r
      end, 3000)
      vim.wait(5000, function()
        return rooms ~= nil and ready ~= nil
      end, 5)
    end)
    vim.fn.jobstart, vim.system, vim.g.mdview_server_port = saved.jobstart, saved.system, saved.port
    state.set_token(token)
    f.close()
    assert(ok, err)
    assert.are.same({ "room.md" }, rooms)
    assert.is_true(ready)
  end)

  it("@network an empty 204 is a success without lines", function()
    local f = fixture(function()
      return "HTTP/1.0 204 No Content\r\n\r\n"
    end)
    local got = post(("http://127.0.0.1:%d/control"):format(f.port), "{}")
    f.close()
    assert.are.equal(0, got.code)
    assert.is_nil(got.out)
  end)
end)
