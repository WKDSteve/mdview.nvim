-- @cache-inputs TESTS/sheets/ native/server/
---@module 'tests.nvim.relay_standin_spec'
-- The stand-in relay of the test sheets (TESTS/sheets/relay_standin.mjs) must not drift away from the real one
-- (native/server, Go). Three nets:
-- * TESTS/sheets/relay_routes.json, which the stand-in enforces, says what the Go sources say: the same routes and
--   handlers, the same methods, a token check where there is one, and which of the two is checked first.
-- * Every route Neovim and the client use is one the Go relay registers: a rename on one side shows here.
-- * One list of requests gets the same status codes from the stand-in and from the real relay. The real one only runs
--   where it is built; elsewhere the case is a reported skip that says so, and the sheets that take either relay ran
--   with the stand-in.

---@diagnostic disable: undefined-global

local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h"))
local TOKEN = "standin spec&token"

---@param path string
---@return string
local function read(path)
  return (table.concat(vim.fn.readfile(root .. "/" .. path), "\n"):gsub("\r", ""))
end

---The Go sources of the relay's main package, without the tests.
---@return string
local function go_source()
  local out = {}
  for _, path in ipairs(vim.fn.glob(root .. "/native/server/*.go", true, true)) do
    if not path:find("_test.go", 1, true) then
      out[#out + 1] = read("native/server/" .. vim.fs.basename(path))
    end
  end
  return table.concat(out, "\n")
end

---@param list string[]
---@return string[]
local function sorted(list)
  table.sort(list)
  return list
end

---What the Go sources say about each registered route, in the shape of relay_routes.json.
---@return table<string, table>
local function go_routes()
  local src = go_source()
  local out = {}
  -- the queues' routes are wrapped, so a held /events request wakes up: the handler inside counts
  local main = read("native/server/main.go"):gsub("queued%.ringing%((handle%w+%b())%)", "%1")
  for route, handler in main:gmatch('mux%.HandleFunc%("(/[%w_/]+)", (%w+)') do
    local body = src:match("\nfunc " .. handler .. "(%b().-\n}\n)")
    assert(body, "no func " .. handler .. " in native/server")
    local methods, seen = {}, {}
    for m in body:gmatch("http%.Method(%u%l+)") do
      if not seen[m] then
        seen[m] = true
        methods[#methods + 1] = m:upper()
      end
    end
    local token_at = body:find("relay.ValidToken(", 1, true)
    local method_at = body:find("r.Method", 1, true)
    out[route] = {
      handler = handler,
      methods = sorted(methods),
      token = token_at ~= nil,
      first = token_at and ((method_at and method_at < token_at) and "method" or "token") or nil,
    }
  end
  return out
end

---Every route the Lua side and the client name in a URL, with one file that does.
---@return table<string, string>
local function used_routes()
  local out = {}
  local function scan(dir, ext, patterns)
    for _, path in ipairs(vim.fn.glob(root .. "/" .. dir .. "/**/*" .. ext, true, true)) do
      local rel = vim.fs.normalize(path):sub(#root + 2)
      for line in (read(rel) .. "\n"):gmatch("(.-)\n") do
        if not line:match("^%s*%-%-") and not line:match("^%s*//") and not line:match("^%s*%*") then
          for _, pattern in ipairs(patterns) do
            for name in line:gmatch(pattern) do
              out["/" .. name] = rel
            end
          end
        end
      end
    end
  end
  scan("lua", ".lua", { 'base%(port%) %.%. "/(%l+)', 'port, "/(%l+)"', '"/(%l+)%?', 'url_for%("(%l+)"' })
  scan("src/client", ".ts", { "`/(%l+)%?", "'/(%l+)%?", "}/(ws)%?" })
  -- The one request per kind of an older relay (inbound_poll's KINDS) names its routes in a list.
  for name in read("lua/mdview/adapter/inbound_poll.lua"):match("local KINDS = (%b{})"):gmatch('"(%l+)"') do
    out["/" .. name] = "lua/mdview/adapter/inbound_poll.lua"
  end
  return out
end

-- { method, path, body, status, token = false (none) or another one, body = the JSON it must answer }
local LONG = ("x"):rep(9000)
local REQUESTS = {
  { "GET", "/health", nil, 200, token = false },
  { "GET", "/", nil, 200, token = false },
  { "GET", "/no-such-route", nil, 404 },
  { "POST", "/update?key=a", "# text", 204 },
  { "POST", "/update", "# text", 400 },
  { "POST", "/update?key=a", "# text", 403, token = "wrong" },
  { "POST", "/update?key=a", "# text", 403, token = false },
  { "GET", "/update?key=a", nil, 405 },
  { "GET", "/update?key=a", nil, 405, token = "wrong" },
  { "POST", "/scroll?key=a", "1/2", 204 },
  { "POST", "/doc?key=a", "/tmp/a.md", 204 },
  { "POST", "/control?key=a", "{}", 200, body = '{"tabs":[]}' },
  { "POST", "/control?key=a&after=x", "{}", 400 },
  { "POST", "/diff?key=a", "{}", 204 },
  { "POST", "/spans?key=a", "{}", 204 },
  { "POST", "/spotlight", "{}", 204 },
  { "POST", "/keys", "{}", 204 },
  { "POST", "/keys", LONG, 413 },
  { "POST", "/close", "", 204 },
  { "POST", "/clientlog", "a line", 204 },
  { "PUT", "/nav?key=a", "b.md", 405 },
  { "PUT", "/nav?key=a", "b.md", 403, token = "wrong" },
  { "POST", "/nav?key=a", " ", 400 },
  { "POST", "/nav?key=a", "b.md", 204 },
  { "POST", "/nav?key=a&intent=new", "c.md", 204 },
  {
    "GET",
    "/nav",
    nil,
    200,
    body = '[{"key":"a","href":"b.md"},{"key":"a","href":"c.md","intent":"new"}]',
  },
  { "GET", "/nav", nil, 200, body = "null" },
  { "POST", "/toggle?key=a", "3", 400 },
  { "POST", "/toggle?key=a", "0:1", 400 },
  { "POST", "/toggle?key=a&doc=d&expected=e", "3:1", 204 },
  { "POST", "/toggle?key=a&doc=" .. LONG, "3:1", 400 },
  { "POST", "/field?key=a", "{}", 400 },
  { "POST", "/field?key=a", '{"name":"n","value":"v"}', 204 },
  { "POST", "/edit?key=a", '{"start":2,"end":1,"expected":"","text":""}', 400 },
  { "POST", "/edit?key=a", '{"start":1,"end":2,"expected":"x","text":"y"}', 204 },
  { "POST", "/scrollback?key=a", "half", 400 },
  { "POST", "/scrollback?key=a", "1.5", 204 },
  { "GET", "/cursor", nil, 405 },
  { "POST", "/cursor?key=a", '{"line":0,"col":1}', 400 },
  { "POST", "/cursor?key=a", '{"line":2,"col":1}', 204 },
  {
    "GET",
    "/events",
    nil,
    200,
    body = '{"nav":null,"toggle":[{"key":"a","doc":"d","line":3,"expected":"e","checked":true}],'
      .. '"field":[{"key":"a","name":"n","value":"v"}],'
      .. '"edit":[{"key":"a","start":1,"end":2,"expected":"x","text":"y"}],'
      .. '"scrollback":{"key":"a","ratio":1},"cursor":{"key":"a","line":2,"col":1},"tabs":0}',
  },
  { "GET", "/ws?key=a", nil, 403 },
  { "GET", "/handoff", nil, 403 },
  { "POST", "/handoff?accept=x&url=nothing", "", 400 },
  { "POST", "/handoff?accept=x&url=%3Fkey%3Da", "", 200, body = '{"taken":false}' },
  { "GET", "/attach", nil, 200 },
  { "POST", "/detach?client=c", "", 200, body = '{"clients":0}' },
}

-- The same for a relay started with --shared: who owns a room, and who gets its write-backs.
local STATUS = '{"protocol":1,"shared":true,"clients":%d,"owners":%s,"tabs":[],"tabSeq":{},"pictures":true}'
local SHARED_REQUESTS = {
  { "GET", "/attach", nil, 200, body = STATUS:format(0, "{}") },
  { "GET", "/attach?client=one", nil, 403, token = "wrong" },
  { "GET", "/attach?client=one", nil, 200, body = STATUS:format(1, "{}") },
  { "POST", "/update?key=a&client=one", "text", 204 },
  { "GET", "/attach?client=two", nil, 200, body = STATUS:format(2, '{"a":"one"}') },
  { "POST", "/nav?key=a", "b.md", 204 },
  { "POST", "/scrollback?key=a", "0.5", 204 },
  { "GET", "/nav?client=two", nil, 200, body = "null" },
  { "GET", "/scrollback?client=two", nil, 200, body = "null" },
  { "GET", "/scrollback?client=one", nil, 200, body = '{"key":"a","ratio":0.5}' },
  { "GET", "/nav?client=one", nil, 200, body = '[{"key":"a","href":"b.md"}]' },
  { "POST", "/doc?key=a&client=two", "/tmp/a.md", 204 },
  { "GET", "/attach", nil, 200, body = STATUS:format(2, '{"a":"two"}') },
  { "POST", "/detach?client=two", "", 200, body = '{"clients":1}' },
  { "GET", "/attach", nil, 200, body = STATUS:format(1, "{}") },
}

---Send `requests` to a relay started as `cmd` and compare the status codes (and the JSON, where one is named).
---@param cmd string[]
---@param requests table[]
---@return nil
local function check_requests(cmd, requests)
  local web = vim.fn.tempname()
  vim.fn.mkdir(web, "p")
  vim.fn.writefile({ "<!doctype html>" }, web .. "/index.html")
  local tail = { "--port", tostring(math.random(20000, 39000)), "--token", TOKEN, "--web-root", web }
  local out = ""
  local job = vim.system(vim.list_extend(vim.deepcopy(cmd), tail), {
    text = true,
    stdout = function(_, data)
      out = out .. (data or "")
    end,
  })
  local ok, err = pcall(function()
    local port
    vim.wait(10000, function()
      port = out:match("Running on http://localhost:(%d+)")
      return port ~= nil
    end, 10)
    assert(port, "the relay printed no port: " .. out)
    local uri = require("mdview.helper.uri")
    for _, r in ipairs(requests) do
      local url = ("http://127.0.0.1:%s%s"):format(port, r[2])
      if r.token ~= false then
        url = url .. (url:find("?", 1, true) and "&" or "?") .. "token=" .. uri.encode(r.token or TOKEN, "rfc2396")
      end
      local args = { "curl", "-sS", "--max-time", "5", "-w", "\n%{http_code}", "-X", r[1] }
      if r[3] then
        vim.list_extend(args, { "--data-binary", r[3] })
      end
      args[#args + 1] = url
      local res = vim.system(args, { text = true }):wait(10000)
      local body, status = (res.stdout or ""):match("^(.*)\n(%d+)%s*$")
      local what = ("%s %s"):format(r[1], r[2]:sub(1, 60))
      assert.are.equal(what .. " -> " .. r[4], what .. " -> " .. tostring(status))
      if r.body then
        assert.are.same(vim.json.decode(r.body), vim.json.decode(body), what)
      end
    end
  end)
  job:kill(9)
  job:wait(5000)
  vim.fn.delete(web, "rf")
  assert(ok, err)
end

describe("the stand-in relay of the test sheets", function()
  local routes = vim.json.decode(read("TESTS/sheets/relay_routes.json"))

  it("has the routes, methods and token checks of the Go relay", function()
    local real = go_routes()
    assert.are.same(sorted(vim.tbl_keys(real)), sorted(vim.tbl_keys(routes)))
    for route, want in pairs(real) do
      local got = vim.deepcopy(routes[route])
      got.standin = nil
      got.methods = sorted(got.methods)
      assert.are.same(want, got, route)
    end
  end)

  it("knows no route Neovim or the client uses that the Go relay does not register", function()
    local used = used_routes()
    -- The scan sees the ones it must see: a pattern that no longer matches is not a pass.
    for _, route in ipairs({ "/update", "/doc", "/control", "/events", "/attach", "/handoff", "/ws", "/nav" }) do
      assert(used[route], "the scan found no use of " .. route)
    end
    for route, file in pairs(used) do
      assert(routes[route], ("%s names %s, which native/server/main.go does not register"):format(file, route))
    end
  end)

  it("answers as REQUESTS says @spawn", function()
    if vim.fn.executable("node") ~= 1 then
      print("n/a  node is not installed")
      return
    end
    local cmd = { vim.fn.exepath("node"), root .. "/TESTS/sheets/relay_standin.mjs" }
    check_requests(cmd, REQUESTS)
    cmd[#cmd + 1] = "--shared"
    check_requests(cmd, SHARED_REQUESTS)
  end)

  it("answers as the real relay does @spawn", function()
    local binary = require("mdview.adapter.server_args").local_built_binary()
    if not binary then
      print("n/a  no built relay (node scripts/build-go.mjs): the sheets that take either relay ran with the stand-in")
      return
    end
    check_requests({ binary }, REQUESTS)
    check_requests({ binary, "--shared" }, SHARED_REQUESTS)
  end)
end)
