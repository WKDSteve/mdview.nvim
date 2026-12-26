---@module 'mdview.adapter.relay_http'
-- Requests to the relay over a plain TCP connection, without curl.
--
-- `post_async` carries every push and `get_async` the polls (`/events` every
-- 250 ms, the heartbeat, `/health`). A curl process per push held the editor for
-- 6 ms in the median and for more than 50 ms in 5 % of the pushes on Windows
-- (up to 264 ms); the connection costs under 1 ms.
--
-- `request_sync` is for the few requests that must finish before the caller goes on -- the close
-- signal and the detach right before the relay or Neovim goes away, the probe
-- of a shared relay on `:MDView start`. With curl each of them cost a process
-- start on the editor thread: on Windows 150-450 ms under load, even when the
-- relay answers in 2 ms. A loopback connection costs a few milliseconds.
--
-- HTTP/1.0 with `Connection: close`: the relay (Go net/http) answers and closes,
-- so the answer is everything read until EOF. Only what these callers need:
-- no redirects, no chunked bodies (the relay sends none for these routes).

local relay_url = require("mdview.adapter.relay_url")

local M = {}

--- Send `method target` to the relay on `port` and wait up to `timeout_ms` for
--- the whole answer. The body of any HTTP answer (as `curl -sS` printed it, any
--- status); nil and a reason when nothing answered in time.
---
--- Waits with vim.wait, so it must not run in a fast callback (`vim.in_fast_event()`).
---@param port integer
---@param method "GET"|"POST"
---@param target string # path and query, e.g. "/close?token=..."
---@param timeout_ms integer
---@return string|nil body, string|nil err
function M.request_sync(port, method, target, timeout_ms)
  local uv = vim.uv or vim.loop
  local tcp = uv.new_tcp()
  if not tcp then
    return nil, "no TCP handle"
  end
  local chunks = {}
  local done, err = false, nil

  ---@param e string|nil
  local function finish(e)
    if done then
      return
    end
    done, err = true, e
    if not tcp:is_closing() then
      tcp:close()
    end
  end

  local request = ("%s %s HTTP/1.0\r\nHost: %s:%d\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"):format(
    method,
    target,
    relay_url.HOST,
    port
  )
  local ok, rc, cerr = pcall(tcp.connect, tcp, relay_url.HOST, port, function(connect_err)
    if connect_err then
      finish(connect_err)
      return
    end
    tcp:read_start(function(read_err, data)
      if read_err then
        finish(read_err)
      elseif data then
        chunks[#chunks + 1] = data
      else
        finish(nil)
      end
    end)
    tcp:write(request)
  end)
  if not ok or not rc then
    finish(tostring(ok and cerr or rc))
  end

  vim.wait(timeout_ms, function()
    return done
  end, 5)
  if not done then
    finish("timeout after " .. timeout_ms .. " ms")
  end
  if err then
    return nil, err
  end

  local answer = table.concat(chunks)
  local head, body = answer:match("^(.-)\r\n\r\n(.*)$")
  if not head or not head:match("^HTTP/1%.%d %d%d%d") then
    return nil, "no HTTP answer"
  end
  return body, nil
end

--- curl's exit codes, which the callers of a push already speak.
M.E_CONNECT = 7
M.E_TIMEOUT = 28
M.E_EMPTY = 52
M.E_SEND = 55
M.E_URL = 3

---@param text string
---@return string[]|nil # the non-empty lines, as a curl job collected them
local function lines_of(text)
  local out = {}
  for line in text:gmatch("[^\r\n]+") do
    out[#out + 1] = line
  end
  return #out > 0 and out or nil
end

--- One request to `url` (`http://127.0.0.1:<port>/…`) without blocking.
--- `cb(code, stdout_lines, stderr_lines)` runs on the main loop: code 0 when the
--- relay answered (whatever the status, `stdout_lines` its body), else one of the
--- `E_*` codes with the reason in `stderr_lines`.
---@param method "GET"|"POST"
---@param url string
---@param body string|nil # sent with a POST
---@param timeout_ms integer
---@param cb fun(code: integer, stdout_lines: string[]|nil, stderr_lines: string[]|nil)
---@return fun() cancel # closes the connection; `cb` is not called after it
local function request_async(method, url, body, timeout_ms, cb)
  local uv = vim.uv or vim.loop
  local host, port, target = url:match("^http://([^/:]+):(%d+)(/.*)$")
  -- The body is the user's buffer and the URL carries the session token: the
  -- loopback address only, whatever the caller hands in.
  local tcp = host == require("mdview.adapter.relay_url").HOST and uv.new_tcp()
  local timer = tcp and uv.new_timer()
  local chunks = {}
  local done, cancelled = false, false

  local function cancel()
    cancelled, done = true, true
    if timer and not timer:is_closing() then
      timer:close()
    end
    if tcp and not tcp:is_closing() then
      tcp:close()
    end
  end

  local function finish(code, reason)
    if done then
      return
    end
    done = true
    if timer and not timer:is_closing() then
      timer:close()
    end
    if tcp and not tcp:is_closing() then
      tcp:close()
    end
    local answer = table.concat(chunks)
    local head, payload = answer:match("^(.-)\r\n\r\n(.*)$")
    if head and head:match("^HTTP/1%.%d %d%d%d") then
      -- An answer that came is the answer, even when the send side broke after.
      code, reason = 0, nil
    elseif code == 0 then
      code, reason = M.E_EMPTY, "empty reply from the relay"
    end
    vim.schedule(function()
      if not cancelled then
        cb(code, code == 0 and lines_of(payload) or nil, reason and { reason } or nil)
      end
    end)
  end

  if not (tcp and timer) then
    -- Without the query: it holds the token, and this line is logged.
    finish(M.E_URL, "cannot send to " .. (tostring(url):gsub("%?.*$", "")))
    return cancel
  end
  timer:start(timeout_ms, 0, function()
    finish(M.E_TIMEOUT, "no answer within " .. timeout_ms .. " ms")
  end)
  local head = ("%s %s HTTP/1.0\r\nHost: %s:%s\r\nConnection: close\r\n"):format(method, target, host, port)
  if body then
    head = head .. ("Content-Type: text/markdown\r\nContent-Length: %d\r\n"):format(#body)
  end
  head = head .. "\r\n"
  local ok, rc, cerr = pcall(tcp.connect, tcp, host, tonumber(port), function(connect_err)
    if done then
      return
    end
    if connect_err then
      finish(M.E_CONNECT, "could not connect: " .. connect_err)
      return
    end
    tcp:read_start(function(read_err, data)
      if read_err then
        finish(M.E_EMPTY, read_err)
      elseif data then
        chunks[#chunks + 1] = data
      else
        finish(0)
      end
    end)
    tcp:write({ head, body or "" }, function(write_err)
      if write_err then
        finish(M.E_SEND, "send failed: " .. write_err)
      end
    end)
  end)
  if not ok or not rc then
    finish(M.E_CONNECT, "could not connect: " .. tostring(ok and cerr or rc))
  end
  return cancel
end

--- POST `body`; see `request_async` above for `cb`.
---@param url string
---@param body string
---@param timeout_ms integer
---@param cb fun(code: integer, stdout_lines: string[]|nil, stderr_lines: string[]|nil)
---@return nil
function M.post_async(url, body, timeout_ms, cb)
  request_async("POST", url, body, timeout_ms, cb)
end

--- GET, the same way.
---@param url string
---@param timeout_ms integer
---@param cb fun(code: integer, stdout_lines: string[]|nil, stderr_lines: string[]|nil)
---@return fun() cancel
function M.get_async(url, timeout_ms, cb)
  return request_async("GET", url, nil, timeout_ms, cb)
end

return M
