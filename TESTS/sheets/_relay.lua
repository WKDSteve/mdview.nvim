-- TESTS/sheets/_relay.lua -- the setup of the feature sheets that run the real relay (mdview-preview, -shared-relay,
-- -standalone, -health, -diagnose, -paragraph-tabs). Not a sheet (`testing.sheet` only reads *.sheet.lua); the first
-- step of such a sheet runs `dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").setup({ ... })`, the child's cwd
-- is the project root. The directory is in the spec's @cache-inputs.
--
-- Unlike the binding sheets (_bindings.lua), nothing of the transport is replaced: these sheets exist so that
-- `testing perf` sees the processes a preview really starts -- the relay, the curl of the
-- browser->Neovim poll (inbound_poll, every 250 ms) and the short blocking curls of /health, /close and /attach.
--
-- * The relay is the one built inside this checkout (`node scripts/build-go.mjs` or `npm run build:go` writes
--   native/server/mdview-server[.exe]; CI builds it before the suite). A sheet `requires` it: without a build it is a
--   reported skip, never a download of the release (adapter/install would fetch it from GitHub).
-- * It listens on a free port of 127.0.0.1 picked here, so a preview the user runs on 43219 is never touched.
-- * The client bundle is a stand-in page in a temp folder (`dev.web_root`): no sheet loads it, the browser is the
--   recording stand-in `mdview-sheet-browser` (`fakes`) in "isolated" mode, as in _bindings.lua.
-- * A browser click is played by `_G.browser_tick(line)`: the request the client sends for a ticked checkbox
--   (POST /toggle), made with curl from the sheet (the sheet's preparation in `testing perf`).
-- * Sheets about Neovim's side alone (`either = true`) also run where the relay is not built: with the stand-in
--   TESTS/sheets/relay_standin.mjs, which speaks the same protocol (TESTS/nvim/relay_standin_spec.lua keeps it to the
--   Go sources). With the real relay when there is one; the sheet's `measure` "real relay" says which it was (1: the
--   real one, 0: the stand-in). `standin = "silent"|"exit"` always takes the stand-in, for a failure the real relay
--   does not have on demand.
--
-- Messages: vim.notify is a recorder (`_G.msgs`); `_G.heard(text)` says whether any message so far contains `text`.

-- luacheck: globals vim
---@diagnostic disable: duplicate-set-field

local uri = require("mdview.helper.uri")
local M = {}

-- LuaJIT starts every process with the same seed: sheets that run at once would try the same ports in the same order.
math.randomseed(vim.uv.hrtime())

---@type { msg: string, level: integer? }[]
_G.msgs = {}

---Whether any message so far contains `text` (plain).
---@param text string
---@return boolean
function _G.heard(text)
  for _, m in ipairs(_G.msgs) do
    if m.msg:find(text, 1, true) then
      return true
    end
  end
  return false
end

---The relay binary of this checkout, or nil (the `requires` of the sheets).
---@return string|nil
function M.relay_binary()
  return require("mdview.adapter.server_args").local_built_binary()
end

---The relay an `either` sheet runs with here: "relay" (built in this checkout), "stand-in" (node) or nil (neither).
---@return "relay"|"stand-in"|nil
function M.relay_kind()
  if M.relay_binary() then
    return "relay"
  end
  return vim.fn.executable("node") == 1 and "stand-in" or nil
end

---Start the stand-in relay wherever mdview would start the real one: `resolve()` still builds the arguments, only the
---program is node with the script in front of them.
---@param mode string "" or a mode of relay_standin.mjs
---@return nil
local function use_standin(mode)
  local server_args = require("mdview.adapter.server_args")
  local real = server_args.resolve
  server_args.resolve = function(...)
    local cmd, args, cwd, err = real(...)
    if cmd then
      table.insert(args, 1, vim.fn.getcwd() .. "/TESTS/sheets/relay_standin.mjs")
      table.insert(args, 2, "--standin=" .. mode)
    end
    return cmd, args, cwd, err
  end
end

---A port of 127.0.0.1 nobody listens on right now, between 20000 and 39999. Not one the system hands out for port 0:
---that comes from the ephemeral range (on Windows up to 65535), and `:MDView standalone` listens on
---`server_port + 100`, which must still be a port.
---@return integer
function M.free_port()
  for _ = 1, 100 do
    local port = math.random(20000, 39999)
    local tcp = assert(vim.uv.new_tcp())
    -- `bind` alone says nothing: libuv reports a port another socket listens on only at `listen` (EADDRINUSE).
    local ok = tcp:bind("127.0.0.1", port) and tcp:listen(1, function() end)
    tcp:close()
    if ok then
      return port
    end
  end
  error("no free port of 127.0.0.1 between 20000 and 39999")
end

---Have the detached relay `pid` ended when the editor of the sheet is gone (TESTS/sheets/_relay_guard.lua): a red
---sheet does not reach the step that ends it. The editor of the sheet, not the one that started the relay: in
---mdview-standalone-follows that is a second Neovim, which quits on purpose.
---@param pid integer
---@return nil
function M.guard(pid)
  local owner = vim.g.mdview_sheet_editor or vim.uv.os_getpid()
  local script = vim.fn.getcwd() .. "/TESTS/sheets/_relay_guard.lua"
  local cmd =
    { vim.v.progpath, "-n", "-i", "NONE", "-u", "NONE", "-l", script, "start", tostring(pid), tostring(owner) }
  -- Waited for: a kill of this editor right after must find the guard outside its tree. No output pipes: on Windows
  -- the guard inherits them, and `wait()` returns only once they are closed.
  local res = vim.system(cmd, { stdout = false, stderr = false }):wait(10000)
  assert(res.code == 0, "no guard for the relay, exit code " .. res.code)
end

---@class mdview.sheet.RelayOpts
---@field experimental? table
---@field shared? boolean
---@field idle_timeout_s? integer
---@field browser? table
---@field web_root? string
---@field either? boolean without a built relay take the stand-in (relay_standin.mjs)
---@field standin? "silent"|"exit" always the stand-in, failing this way
---@field files? table<string, string[]> more files of the fixture folder: name -> lines
---@field config? table further keys of `mdview.setup`

---@param opts? mdview.sheet.RelayOpts
---@return boolean
function M.setup(opts)
  opts = opts or {}

  vim.opt.shortmess:append("I")
  vim.o.swapfile = false
  _G.msgs = {}
  vim.notify = function(msg, level)
    _G.msgs[#_G.msgs + 1] = { msg = tostring(msg), level = level }
    local relay = tostring(msg):match("standalone preview started %(pid (%d+)%)")
    if relay then
      M.guard(tonumber(relay) --[[@as integer]])
    end
  end

  -- The fixture: a Markdown file with two task-list items (realpath: on macOS tempname() is below /var, a link to
  -- /private/var, and mdview keys a document by its resolved path).
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  tmp = vim.fs.normalize(vim.uv.fs_realpath(tmp) or tmp)
  _G.fixture = tmp
  vim.g.mdview_sheet_fixture = tmp
  vim.fn.writefile(
    { "# Alpha", "", "- [ ] first task", "- [ ] second task", "", "## Beta", "", "text" },
    tmp .. "/doc.md"
  )

  for name, lines in pairs(opts.files or {}) do
    vim.fn.mkdir(vim.fs.dirname(tmp .. "/" .. name), "p")
    vim.fn.writefile(lines, tmp .. "/" .. name)
  end

  local web = tmp .. "/web"
  vim.fn.mkdir(web, "p")
  vim.fn.writefile({ "<!doctype html><title>mdview sheet</title>" }, web .. "/index.html")

  _G.port = M.free_port()
  _G.relay_is_real = not opts.standin and M.relay_binary() ~= nil
  local standin = opts.standin or (opts.either and not _G.relay_is_real and "") or nil
  if standin then
    use_standin(standin)
  end

  require("mdview").setup(vim.tbl_extend("error", {
    deps_popup = false,
    server_port = _G.port,
    -- `web_root`: the client bundle of this checkout, for a sheet with a real page (mdview-cursor-band-page)
    dev = { web_root = opts.web_root or web, binary_path = standin and vim.fn.exepath("node") or nil },
    browser = vim.tbl_extend("force", {
      highlighter = "hljs",
      focus = "nvim",
      cursor_marker = "caret",
      open_mode = "isolated",
      browser_cmd = "mdview-sheet-browser",
      -- The stand-in exits at once; a real browser stays, so its exit must not end the session.
      stop_on_browser_exit = false,
      -- A CI machine has no DISPLAY; the stand-in needs none.
      require_display = false,
    }, opts.browser or {}),
    experimental = opts.experimental or {},
    shared_relay = { enabled = opts.shared == true, idle_timeout_s = opts.idle_timeout_s },
  }, opts.config or {}))
  return true
end

---Open the fixture document in the current window.
---@return boolean
function _G.open_doc()
  vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/doc.md"))
  return vim.bo.filetype == "markdown"
end

---The session is up and the relay answered /health (or /attach).
---@return boolean
function _G.relay_ready()
  return require("mdview.core.state").get_server() ~= nil and require("mdview.adapter.ws_client")._ready == true
end

---The calls of the browser stand-in.
---@return { argv: string[] }[]
function _G.browser()
  return require("testing.fake_programs").read(vim.env.TESTING_FAKES, "mdview-sheet-browser")
end

---Whether the browser stand-in was called `n` times in all. Any other number is an error that says what there is to
---know: every call with its arguments (without the session token), the session and the last messages. With `ms`, for a
---`wait` step: too few calls are `false` until `ms` after the first question, below the timeout of the step, whose own
---message knows nothing of this. It does not wait itself: a tab is started after a `vim.wait` of mdview, and a wait
---that runs inside that one keeps it, and the tab, until it is over.
---@param n integer
---@param ms? integer
---@return boolean
function _G.browser_calls(n, ms)
  local calls = _G.browser()
  if #calls == n then
    return true
  end
  _G.browser_asked = _G.browser_asked or {}
  _G.browser_asked[n] = _G.browser_asked[n] or vim.uv.hrtime()
  if #calls < n and (vim.uv.hrtime() - _G.browser_asked[n]) / 1e6 < (ms or 0) then
    return false
  end
  local said = {}
  for i, call in ipairs(calls) do
    said[#said + 1] = ("call %d: %s"):format(i, table.concat(call.argv, " "))
  end
  local state = require("mdview.core.state")
  said[#said + 1] = ("session attached: %s, relay: %s"):format(state.is_attached(), state.get_server() ~= nil)
  for i = math.max(1, #_G.msgs - 4), #_G.msgs do
    said[#said + 1] = "message: " .. _G.msgs[i].msg
  end
  local text = table.concat(said, " | "):gsub("token=[^&%s]+", "token=..."):gsub("%s*\n%s*", " ")
  error(("the browser was started %d times, not %d | %s"):format(#calls, n, text), 0)
end

---`http://127.0.0.1:<port>/<route>?token=<token>` of the running session, plus `query` (already encoded).
---@param route string
---@param query? string
---@return string
function _G.relay_url(route, query)
  local port = vim.g.mdview_server_port or _G.port
  local token = require("mdview.core.state").get_token() or ""
  return ("http://127.0.0.1:%d/%s?token=%s%s"):format(port, route, uri.encode(token), query or "")
end

---What the preview tab sends when a checkbox on `line` is ticked: POST /toggle for the room of the current buffer.
---@param line integer
---@return boolean
function _G.browser_tick(line)
  local key = require("mdview.core.state").get_preview_key() or require("mdview.helper.target_key").resolve(0)
  local doc = vim.api.nvim_buf_get_name(0)
  local query = ("&key=%s&doc=%s"):format(uri.encode(key), uri.encode(doc))
  _G.tick_result = nil
  vim.system(
    -- 204 has no body: stdout is the status code alone.
    {
      "curl",
      "-sS",
      "--max-time",
      "2",
      "-w",
      "%{http_code}",
      "-X",
      "POST",
      "--data-binary",
      line .. ":1",
      _G.relay_url("toggle", query),
    },
    { text = true },
    function(res)
      _G.tick_result = vim.trim(res.stdout or "")
    end
  )
  return true
end

---A request the page of the room `key` sends (default: the room of the open tab), made with curl: `route` with `body`,
---`query` already encoded. `_G.page_status` is the status code once it is answered.
---@param route string
---@param body string
---@param query? string
---@param key? string
---@return boolean
function _G.page(route, body, query, key)
  key = key or require("mdview.core.state").get_preview_key() or ""
  _G.page_status = nil
  local url = _G.relay_url(route, "&key=" .. uri.encode(key, "rfc2396") .. (query or ""))
  local cmd = { "curl", "-sS", "--max-time", "5", "-w", "%{http_code}", "-X", "POST", "--data-binary", body, url }
  vim.system(cmd, { text = true }, function(res)
    _G.page_status = vim.trim(res.stdout or "")
  end)
  return true
end

---A stand-in tab joined to the room `key` (M.join_tab), reading what a page would show: `doc()` the path of the last
---"document changed" message, `shows(text)` whether the last content ends with `text` (its last 40 characters),
---`line()` the line of the last scroll ping, `count()` how many contents came, `last(kind)` the last message of a kind
---(the prefix byte of the relay's protocol, or "content").
---@param key string
---@param at? { port: integer, token: string } another session than the running one (see M.join_tab)
---@return table
function _G.tab(key, at)
  local tab = { got = {} }
  tab.job = M.join_tab(key, function(msg)
    tab.got[#tab.got + 1] = msg
  end, at)
  function tab.last(kind)
    for i = #tab.got, 1, -1 do
      if tab.got[i].kind == kind then
        return tab.got[i]
      end
    end
  end
  function tab.doc()
    local m = tab.last(4)
    return m and m.text
  end
  function tab.shows(text)
    local m = tab.last("content")
    return m ~= nil and vim.endswith(vim.trim(m.tail), text)
  end
  function tab.line()
    local m = tab.last(1)
    return m and tonumber(m.text:match("^(%d+)/"))
  end
  function tab.count()
    local n = 0
    for _, m in ipairs(tab.got) do
      n = n + (m.kind == "content" and 1 or 0)
    end
    return n
  end
  -- What says something about a document: its text, a scroll ping or its path (not the list of Neovim's tabs).
  function tab.heard()
    local n = 0
    for _, m in ipairs(tab.got) do
      n = n + ((m.kind == "content" or m.kind == 1 or m.kind == 4) and 1 or 0)
    end
    return n
  end
  return tab
end

---Whether the expression `expr` stays true for `ms` milliseconds (for "nothing happens"); it runs the event loop.
---@param ms integer
---@param expr string
---@return boolean
function _G.holds(ms, expr)
  local check = assert(loadstring("return " .. expr))
  return not vim.wait(ms, function()
    return not check()
  end, 20)
end

---Wait until the tab `tab` got nothing for 300 ms (at most 5 s): pushes are debounced, and the poll of a session keeps
---a `settle` step from ever being idle.
---@param tab table
---@return boolean
function _G.quiet(tab)
  local n, since = #tab.got, vim.uv.now()
  return (
    vim.wait(5000, function()
      if #tab.got ~= n then
        n, since = #tab.got, vim.uv.now()
      end
      return vim.uv.now() - since > 300
    end, 20)
  )
end

---The path of a fixture file, as mdview keys it.
---@param name string
---@return string
function _G.at(name)
  return _G.fixture .. "/" .. name
end

---Open a fixture file in the current window.
---@param name string
---@return boolean
function _G.edit(name)
  vim.cmd.edit(vim.fn.fnameescape(_G.at(name)))
  return true
end

---The document in the URL of the n-th browser call (default: the last one).
---@param n? integer
---@return string|nil
function _G.opened(n)
  local calls = _G.browser()
  local call = calls[n or #calls]
  local key = call and table.concat(call.argv, " "):match("[?&]key=([^&%s]+)")
  return key and require("lib.nvim.uri").decode(key)
end

---Whether the current buffer contains `text` (plain).
---@param text string
---@return boolean
function _G.buf_has(text)
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find(text, 1, true) ~= nil
end

---Another Neovim instance's shared relay: the relay of this checkout started with `--shared` and the discovery file
---of this sandbox, as the first `:MDView start` of another instance leaves it. `_G.other_exit` is its exit code once
---it ended.
---@return boolean
function _G.other_instance()
  local web = _G.fixture .. "/web"
  local shared = require("mdview.adapter.shared_relay")
  vim.fn.mkdir(vim.fs.dirname(shared.discovery_path()), "p")
  _G.other_exit = nil
  _G.other = vim.system({
    M.relay_binary(),
    "--port",
    tostring(_G.port),
    "--token",
    "sheet-other-instance-token",
    "--web-root",
    web,
    "--shared",
    "--discovery-file",
    shared.discovery_path(),
    -- Short, so the relay also ends when the detach of `:MDView stop` did not reach it (the blocking POST /detach
    -- has one second, and a curl to localhost loses 200 ms and more on Windows before it tries 127.0.0.1).
    "--idle-timeout",
    "5",
  }, { text = true }, function(res)
    _G.other_exit = res.code
  end)
  return true
end

---A pid no process has right now (`uv.kill(pid, 0)` fails with ESRCH), counting down from a high one.
---@return integer
local function dead_pid()
  for pid = 4000000, 3000000, -4 do
    local ok, _, name = vim.uv.kill(pid, 0)
    if ok ~= 0 and name == "ESRCH" then
      return pid
    end
  end
  error("no unused pid found")
end

---The discovery file a shared relay leaves when it crashed: its pid is gone, and its port is held by another program
---that accepts a connection but never answers HTTP (`_G.silent`, a server of this editor; a closed port is refused at
---once over libuv, so only a silent listener makes a probe wait for its limit). `_G.stale` is what the file says.
---@return boolean
function _G.stale_discovery()
  local shared = require("mdview.adapter.shared_relay")
  vim.fn.mkdir(vim.fs.dirname(shared.discovery_path()), "p")
  _G.silent_conns = {}
  local port, err
  -- Another program can take the port between `free_port` and `listen`: then the next one.
  for _ = 1, 10 do
    port = M.free_port()
    _G.silent = assert(vim.uv.new_tcp())
    local ok
    ok, err = _G.silent:bind("127.0.0.1", port)
    if ok then
      ok, err = _G.silent:listen(8, function(e)
        if not e then
          local conn = assert(vim.uv.new_tcp())
          _G.silent:accept(conn)
          _G.silent_conns[#_G.silent_conns + 1] = conn
        end
      end)
    end
    if ok then
      break
    end
    _G.silent:close()
    _G.silent = nil
  end
  assert(_G.silent, "no port for the silent listener: " .. tostring(err))
  _G.stale = { protocol = 1, port = port, token = "sheet-stale-token", pid = dead_pid() }
  vim.fn.writefile({ vim.json.encode(_G.stale) }, shared.discovery_path())
  return true
end

---Close the silent listener of `_G.stale_discovery()` and what it accepted.
---@return boolean
function _G.close_silent()
  for _, conn in ipairs(_G.silent_conns or {}) do
    if not conn:is_closing() then
      conn:close()
    end
  end
  if _G.silent and not _G.silent:is_closing() then
    _G.silent:close()
  end
  return true
end

---Time every `discover()` of the shared relay (the real one runs): `_G.discover_ms` is the last one's milliseconds.
---@return boolean
function _G.time_discover()
  local shared = require("mdview.adapter.shared_relay")
  local real = shared.discover
  shared.discover = function(...)
    local t0 = vim.uv.hrtime()
    local info, why = real(...)
    _G.discover_ms = (vim.uv.hrtime() - t0) / 1e6
    _G.discover_why = why
    return info, why
  end
  return true
end

---Whether something accepts a connection on `port` of 127.0.0.1 (waits up to a second for the answer). Not
---`uv.kill(pid, 0)`: a killed detached relay stays a zombie of the editor on Linux and macOS, and a zombie has a pid.
---@param port integer
---@return boolean
function _G.listening(port)
  local tcp = assert(vim.uv.new_tcp())
  local result = nil
  tcp:connect("127.0.0.1", port, function(err)
    result = err == nil
  end)
  vim.wait(1000, function()
    return result ~= nil
  end, 10)
  tcp:close()
  return result == true
end

---Split what a pipe gave into whole lines. A pipe hands its output over in chunks that need not end at a line:
---`rest` is the unfinished line of the chunks before, returned again with what is left of this one.
---@param rest string
---@param data string|nil
---@return string rest
---@return string[] lines
function M.split_lines(rest, data)
  local lines = {}
  rest = rest .. (data or "")
  while true do
    local nl = rest:find("\n", 1, true)
    if not nl then
      break
    end
    local line = rest:sub(1, nl - 1):gsub("\r$", "")
    rest = rest:sub(nl + 1)
    if line ~= "" then
      lines[#lines + 1] = line
    end
  end
  return rest, lines
end

---A stand-in for a preview tab (TESTS/sheets/tab_standin.mjs) joined to the room `key` of the running session: every
---message it gets is handed to `sink` as `{ kind, bytes, tail }`. `at`: the session of another instance.
---@param key string
---@param sink fun(msg: table)
---@param at? { port: integer, token: string }
---@return vim.SystemObj
function M.join_tab(key, sink, at)
  local token = at and at.token or require("mdview.core.state").get_token() or ""
  local port = at and at.port or vim.g.mdview_server_port or _G.port
  return M.json_lines({ "tab_standin.mjs", tostring(port), token, key }, sink)
end

---Run a node script of this folder; `sink` gets every JSON line it prints.
---@param args string[] the script's file name, then its arguments
---@param sink fun(msg: table)
---@return vim.SystemObj
function M.json_lines(args, sink)
  local cmd = { "node", vim.fn.getcwd() .. "/TESTS/sheets/" .. args[1] }
  vim.list_extend(cmd, args, 2)
  local rest = ""
  return vim.system(cmd, {
    text = true,
    stdout = function(_, data)
      local lines
      rest, lines = M.split_lines(rest, data)
      for _, line in ipairs(lines) do
        local ok, msg = pcall(vim.json.decode, line)
        if ok then
          sink(msg)
        end
      end
    end,
  })
end

---The tab the session `token` on `port` left open: it waits for the next session (TESTS/sheets/waiting_tab.mjs).
---`waiting` once it runs, `query` once a session took it.
---@param port integer
---@param token string
---@return table
function _G.left_tab(port, token)
  local tab = {}
  tab.job = M.json_lines({ "waiting_tab.mjs", tostring(port), token }, function(msg)
    tab.waiting = tab.waiting or msg.waiting
    tab.query = msg.query or tab.query
  end)
  return tab
end

---A second Neovim (`--embed`, headless) with this one's runtimepath, set up by the same M.setup: `lua(code)` runs in
---it and returns what it returns, `kill()` ends it as a crash does (SIGKILL: no VimLeavePre, nothing detached).
---@param opts mdview.sheet.RelayOpts
---@return table
function _G.second_nvim(opts)
  local child = {}
  local chan = vim.fn.jobstart({ vim.v.progpath, "--embed", "--headless", "-u", "NONE", "-i", "NONE" }, {
    rpc = true,
    on_exit = function()
      child.gone = true
    end,
  })
  assert(chan > 0, "no second Neovim")
  local pid = vim.fn.jobpid(chan)
  function child.lua(code, ...)
    return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... })
  end
  function child.kill()
    return vim.uv.kill(pid, "sigkill")
  end
  child.lua([[vim.g.mdview_sheet_editor = ...]], vim.uv.os_getpid())
  child.lua(
    [[vim.o.runtimepath = ...
    vim.cmd("runtime plugin/mdview.lua | filetype on") -- `-u NONE` leaves both out
    dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").setup(select(2, ...))]],
    vim.o.runtimepath,
    opts
  )
  return child
end

return M
