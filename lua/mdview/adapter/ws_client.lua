---@module 'mdview.adapter.ws_client'
-- wait_ready helper plus the HTTP transport to the relay: health polling, URL
-- building, non-blocking POST, and the retry/queue path.
--
-- Kept as one file: the four concerns are each a single named local with a
-- clear boundary, so splitting them would add cross-file indirection without
-- the independent, multi-consumer payoff that bindings/ or adapter/browser/
-- get from being split.

-- DEP-01: matches the fallback pattern every other module in this repo
-- already uses -- the fallback keeps it loading on a
-- Neovim below the supported 0.11 (where :checkhealth says so).
local uv = vim.uv or vim.loop
local normalize = require("mdview.helper.normalize")
local uri = require("mdview.helper.uri")
local log = require("mdview.helper.log")
local shared_relay = require("mdview.adapter.shared_relay")
local relay_url = require("mdview.adapter.relay_url")
local retry_backoff = require("lib.nvim.patterns.retry_backoff")

-- Unlike config/init.lua's and init.lua's plain `create("")` (no popup,
-- follows the future global default), these specific messages are health-
-- check/HTTP failures that can carry a raw stderr dump -- exactly the
-- long/multi-line case a toast is for, so popup is requested explicitly
-- here rather than waiting on that default.
local notify = require("lib.nvim.notify").create("", { popup = true, source = "mdview" }).notify

local M = {}

local DEFAULT_PORT = 43219

-- Built-in readiness wait, used when `transport.health_timeout_ms` is not
-- configured. 15s, not the old 2s: a freshly built or first-run relay binary
-- can take several seconds to bind while the OS/antivirus scans it, and the
-- launcher gates the browser open on this window (it must — the relay also
-- serves the page, so opening before it's up would just load a browser error
-- page). A 2s cap made the tab intermittently never open — the "worked last
-- time" flakiness. Polling ends the moment /health answers, so a healthy
-- relay still opens in well under a second; only a slow start waits.
M.WAIT_READY_TIMEOUT = M.WAIT_READY_TIMEOUT or 15000

-- How often wait_ready looks whether the relay has announced its port yet
-- (vim.g.mdview_server_port, set by the runner from the relay's first line).
-- A timer tick, no process: short, so readiness is not delayed by a poll period.
M.PORT_WAIT_MS = 20

--- Timing against the relay process, as one `transport` block rather than
--- four separate keys: they are one decision -- how patient to be with a
--- relay that is slow to answer -- and tuning one without the others is how
--- you end up retrying five times inside a timeout that already expired.
---
--- The defaults suit a local relay on a normal machine. A first-run binary
--- being scanned by antivirus, a busy CI box, or a relay reached over a slow
--- link all want more of every one of them.
---@return { health_poll_ms: integer, health_timeout_ms: integer, max_retries: integer, base_retry_ms: integer }
local function transport()
  local defaults = {
    health_poll_ms = 200,
    health_timeout_ms = M.WAIT_READY_TIMEOUT,
    max_retries = 5,
    base_retry_ms = 150,
  }
  local ok, config = pcall(require, "mdview.config")
  if not ok then
    return defaults
  end
  -- mdview.config exposes the live, merged values as `defaults` (see its
  -- module comment); there is no get()/options accessor.
  local t = type(config.defaults) == "table" and config.defaults.transport or nil
  if type(t) ~= "table" then
    return defaults
  end
  local out = {}
  for key, fallback in pairs(defaults) do
    local n = t[key]
    out[key] = (type(n) == "number" and n > 0) and n or fallback
  end
  return out
end
-- Exposed for tests: the config lookup is otherwise only observable by
-- timing a real relay.
M._transport = transport

M.last_request = {}
M._pending = {} -- pending queue: path -> { markdown=..., tries=0 }
M._is_waiting = false

-- Once the server has answered /health once, remember it so subsequent
-- wait_ready calls (live_push wraps EVERY TextChanged in one) short-circuit
-- instead of doing a curl /health round trip per keystroke. Reset whenever
-- the server process is (re)spawned or stopped (launcher.start / stop.stop).
M._ready = false

-- simple helper to construct /health URL
---@internal
---@param port integer
---@return string
local function health_url(port)
  return relay_url.base(port) .. "/health"
end

-- One /health request (adapter/relay_http, no process).
---@internal
---@param url string
---@param cb fun(code:integer)
---@return nil
local function http_get(url, cb)
  require("mdview.adapter.relay_http").get_async(url, 2000, cb)
end

-- Every caller of wait_ready waiting for the same relay shares ONE health poll:
-- at startup the launcher, the live push, the spotlight mirror and the buffer
-- switch each wait, and with a loop each they started a burst of /health curls
-- the moment the port was known (7-9 process starts at once, each blocking the
-- editor thread on Windows). `waiters` holds the callbacks, `polling` says a
-- loop runs; the loop ends when the relay answers, curl is missing, or the last
-- waiter's own timeout has passed.
---@type { cb: fun(ok: boolean), deadline: integer, timeout: integer }[]
local waiters = {}
local polling = false
-- Counts the relays waited for; a poll of an earlier one stops by it.
local relay_gen = 0

--- Forget that the server was seen healthy, so the next M.wait_ready call
--- performs a real /health round trip instead of short-circuiting. Whoever still
--- waits did so for that relay and is dropped without an answer: a `true` from
--- the next relay would open a second tab, a `false` would report a relay that
--- was stopped on purpose as one that does not respond.
---@return nil
function M.reset_ready()
  M._ready = false
  waiters = {}
  polling = false
  relay_gen = relay_gen + 1
end

--- Hand `ok` to every waiter, exactly once; the list is emptied first, so a
--- waiter that calls wait_ready again starts a fresh poll, and one that throws
--- does not cost the others their answer.
---@param ok boolean
---@return nil
local function answer_all(ok)
  local list = waiters
  waiters = {}
  polling = false
  for _, w in ipairs(list) do
    local fine, err = pcall(w.cb, ok)
    if not fine then
      log.debug("wait_ready callback failed: " .. tostring(err), nil, "ws_client", true)
    end
  end
end

--- Answer false to the waiters whose own timeout has passed.
---@return nil
local function expire()
  local now = uv.now()
  local kept, gone = {}, {}
  for _, w in ipairs(waiters) do
    if now >= w.deadline then
      gone[#gone + 1] = w
    else
      kept[#kept + 1] = w
    end
  end
  waiters = kept
  for _, w in ipairs(gone) do
    notify("[mdview] server health-check timed out after " .. tostring(w.timeout) .. "ms", vim.log.levels.ERROR)
    pcall(w.cb, false)
  end
end

--- The one health poll. Started by wait_ready when none runs.
---@return nil
local function run_poll()
  local tcfg = transport()
  local start_time = uv.now()
  local attempt = 0
  local gen = relay_gen
  local poll

  ---@param delay_ms integer
  ---@return nil
  local function again(delay_ms)
    expire()
    if #waiters == 0 then
      polling = false
      return
    end
    vim.defer_fn(poll, delay_ms)
  end

  poll = function()
    if gen ~= relay_gen then
      return
    end
    -- Until the relay printed its port (runner.lua) there is nothing to ask: a
    -- guess at the default port reaches a closed port -- a refused connect
    -- costs ~2 s on Windows -- or the relay of another instance.
    local port = vim.g.mdview_server_port
    if type(port) ~= "number" then
      again(M.PORT_WAIT_MS)
      return
    end
    attempt = attempt + 1

    http_get(health_url(port), function(code)
      if gen ~= relay_gen then
        return
      end
      if code == 0 then
        M._ready = true
        log.debug(
          string.format("server ready after %d ms, attempt %d", uv.now() - start_time, attempt),
          nil,
          "ws_client",
          true
        )
        answer_all(true)
      else
        if attempt % 10 == 0 then
          notify(string.format("[mdview] waiting for server, attempt %d...", attempt), vim.log.levels.INFO)
        end
        again(tcfg.health_poll_ms)
      end
    end)
  end

  poll()
end

--- Wait until server responds on /health or timeout, then call cb(true) /
--- cb(false). Once the server has been seen healthy, later calls short-circuit
--- to cb(true) without another /health round trip. M.reset_ready drops who still
--- waits, unanswered. Callers
--- waiting at the same time share one poll; each keeps its own timeout.
---@param cb fun(ok:boolean)
---@param timeout_ms integer|nil # explicit override; nil = `transport.health_timeout_ms`
function M.wait_ready(cb, timeout_ms)
  cb = cb or function() end

  if M._ready then
    cb(true)
    return
  end

  local timeout = timeout_ms or transport().health_timeout_ms
  waiters[#waiters + 1] = { cb = cb, deadline = uv.now() + timeout, timeout = timeout }
  if polling then
    return
  end
  polling = true
  run_poll()
end

-- internal helper: construct a URL for an mdview-server endpoint,
-- authenticated with the shared session token generated for the currently
-- running process.
---@internal
---@param endpoint string # e.g. "update" or "scroll"
---@param path string # file path being previewed (used as the room key)
---@return string
local function endpoint_url_for(endpoint, path)
  local port = vim.g.mdview_server_port or DEFAULT_PORT
  local normalized = normalize.path_for_url(path)
  local token = require("mdview.core.state").get_token() or ""
  -- On a shared relay every request names this instance: a heartbeat, and for
  -- /update and /doc the claim on the room (see mdview.adapter.shared_relay).
  return string.format("%s/%s?key=%s&token=%s", relay_url.base(port), endpoint, normalized, uri.encode(token))
    .. shared_relay.client_param()
end

-- On a shared relay only the instance that owns the tab's room pushes into it
-- (the focused one); the others stay quiet until they take it over.
---@internal
---@return boolean
local function may_push()
  return shared_relay.may_push()
end

---@internal
---@param path string
---@return string
local function update_url_for(path)
  return endpoint_url_for("update", path)
end

---@internal
---@param path string
---@return string
local function scroll_url_for(path)
  return endpoint_url_for("scroll", path)
end

---@internal
---@param path string
---@return string
local function diff_url_for(path)
  return endpoint_url_for("diff", path)
end

---@internal
---@param path string
---@return string
local function spans_url_for(path)
  return endpoint_url_for("spans", path)
end

---@internal
---@param path string
---@return string
local function doc_url_for(path)
  return endpoint_url_for("doc", path)
end

---@internal
---@param path string
---@return string
local function control_url_for(path)
  return endpoint_url_for("control", path)
end

-- Helper: one HTTP POST to the relay (adapter/relay_http, no process).
-- Callback signature: cb(exit_code:number, stdout_lines:string[]|nil, stderr_lines:string[]|nil)
--
-- The body is the user's buffer text (possibly unsaved): it goes over the
-- loopback connection and nowhere else, never through a shell, a file or an
-- argv. A POST that cannot be made reports so through `cb`, so a caller that
-- waits on it (the spotlight mirror holds a request back while one is in flight)
-- never waits for ever.
---@internal
---@param url URL # target URL for the POST request
---@param body string # request body content
---@param cb fun(exit_code: integer, stdout_lines: string[]|nil, stderr_lines: string[]|nil)? # optional callback invoked on completion
---@param opts? { max_time?: integer } # max_time: the limit in seconds
---@return nil
local function http_post_nonblocking(url, body, cb, opts)
  local limit = ((opts and opts.max_time) or M.POST_TIMEOUT_S) * 1000
  require("mdview.adapter.relay_http").post_async(url, body, limit, cb or function() end)
end

-- ---------------------------------------------------------------------------
-- Ordered lanes. Every POST has a connection of its own, and two sent a few
-- milliseconds apart reach the relay's handlers in either order. For the room's content that
-- can leave an older text as the relay's LastPayload; for /control a stale
-- `{"selection":false}` can land after the new selection. So the posts of one
-- room and one channel go through a lane: at most one POST in flight, the rest
-- queued in order. While queued, a full state replaces what it supersedes, so
-- a burst costs two POSTs (the one in flight and the newest), not one per push.
-- ---------------------------------------------------------------------------

-- A POST that gets no answer must not hold its lane for ever: after
-- this long the next entry goes out anyway (the relay is local; a healthy POST
-- takes milliseconds, a slow first start a few hundred).
M.LANE_STALL_MS = M.LANE_STALL_MS or 5000

-- The limit of one POST without a `max_time` of its own.
M.POST_TIMEOUT_S = 30

---@class mdview.ws_client.LaneEntry
---@field url string
---@field body string
---@field cb fun(exit_code: integer, stdout_lines: string[]|nil, stderr_lines: string[]|nil)|nil
---@field supersedes boolean|nil # a full state: every entry queued before it is dropped
---@field merge_key string|nil # a queued entry with the same merge_key is dropped in favour of this one
---@field on_drop fun()|nil # called when the entry is dropped without being sent
---@field max_time integer|nil # the limit of this POST, in seconds

---@class mdview.ws_client.Lane
---@field busy boolean
---@field token table|nil # identifies the in-flight post, so a late exit after the stall watchdog is ignored
---@field queue mdview.ws_client.LaneEntry[]

---@type table<string, mdview.ws_client.Lane>
M._lanes = {}

-- Counts the sessions that were stopped: a push that was out at that moment
-- finds the relay gone, and that is nothing to report.
M._epoch = M._epoch or 0

---@param entry mdview.ws_client.LaneEntry
local function drop_entry(entry)
  if entry.on_drop then
    pcall(entry.on_drop)
  end
end

---@param name string
local function lane_pump(name)
  local lane = M._lanes[name]
  if not lane or lane.busy then
    return
  end
  local entry = table.remove(lane.queue, 1)
  if not entry then
    M._lanes[name] = nil
    return
  end
  local token = {}
  lane.busy, lane.token = true, token
  local function release()
    if lane.token ~= token then
      return -- already released (stall watchdog) or the lanes were reset
    end
    lane.busy, lane.token = false, nil
    lane_pump(name)
  end
  local epoch = M._epoch
  http_post_nonblocking(entry.url, entry.body, function(code, stdout_lines, stderr_lines)
    local ok, err = true, nil
    if code ~= 0 and epoch ~= M._epoch then
      drop_entry(entry)
    elseif entry.cb then
      ok, err = pcall(entry.cb, code, stdout_lines, stderr_lines)
    end
    release()
    if not ok then
      error(err, 0)
    end
  end, { max_time = entry.max_time })
  if lane.token == token then
    vim.defer_fn(release, M.LANE_STALL_MS)
  end
end

--- Queue a POST on lane `name` and send it as soon as the lane is free.
---@param name string
---@param entry mdview.ws_client.LaneEntry
---@return nil
local function lane_post(name, entry)
  local lane = M._lanes[name]
  if not lane then
    lane = { busy = false, queue = {} }
    M._lanes[name] = lane
  end
  local kept = {}
  for _, queued in ipairs(lane.queue) do
    if entry.supersedes or (entry.merge_key ~= nil and queued.merge_key == entry.merge_key) then
      drop_entry(queued)
    else
      kept[#kept + 1] = queued
    end
  end
  kept[#kept + 1] = entry
  lane.queue = kept
  lane_pump(name)
end

---@param channel "content"|"control"|"spans"|"doc"|"scroll"|"keys"
---@param key string
---@return string
local function lane_name(channel, key)
  return channel .. "\0" .. normalize.path_for_url(key)
end

--- Drop every queued (not yet sent) lane entry; called on :MDView stop. A post
--- already in flight finishes on its own, its exit no longer starts anything.
---@return nil
function M.reset_lanes()
  M._epoch = M._epoch + 1
  for _, lane in pairs(M._lanes) do
    for _, queued in ipairs(lane.queue) do
      drop_entry(queued)
    end
    lane.queue, lane.token, lane.busy = {}, nil, false
  end
  M._lanes = {}
end

-- Replace or augment try_send_pending callback handling to log response body.
---@internal
---@param path string # file path whose pending markdown should be sent
---@return nil
local function try_send_pending(path)
  -- English comment: normalize incoming path and bail out if normalization fails
  local norm_path = normalize.path(path)
  if norm_path then
    path = norm_path
  else
    log.debug("[mdvview.ws_client] normalized path is nil", vim.log.levels.ERROR, "ws_client", true)
    return
  end

  local entry = M._pending[path]
  if not entry then
    return
  end
  entry.tries = (entry.tries or 0) + 1

  local url = update_url_for(path)
  local function on_exit(code, stdout_lines, stderr_lines)
    if M._pending[path] ~= entry then
      return -- superseded by a newer push while this one was out: that one is (or was) sent
    end
    if code == 0 then
      -- success: clear queue
      M._pending[path] = nil
      vim.schedule(function()
        local body = stdout_lines and table.concat(stdout_lines, "\n"):sub(1, 200) or "(empty body)"
        log.debug("queued post success for " .. tostring(url) .. " -> " .. body, nil, "ws_client", true)
      end)
    else
      -- failure: retry/backoff as before
      if stderr_lines and #stderr_lines > 0 then
        -- schedule error message to avoid fast-event restrictions
        vim.schedule(function()
          notify("[mdview.ws_client] http_post stderr: " .. table.concat(stderr_lines, "\n"), vim.log.levels.ERROR)
        end)
      end
      if entry.tries < (entry.max_retries or transport().max_retries) then
        local delay = retry_backoff.delay(entry.tries, {
          base_ms = transport().base_retry_ms,
          factor = 2,
          max_ms = math.huge,
        })
        local epoch = M._epoch
        vim.defer_fn(function()
          if epoch == M._epoch then
            try_send_pending(path)
          elseif M._pending[path] == entry then
            M._pending[path] = nil -- the session this text belonged to is over
          end
        end, delay)
      else
        M._pending[path] = nil
        -- schedule final failure notification
        vim.schedule(function()
          notify(
            "[mdview.ws_client] failed to send markdown for "
              .. tostring(path)
              .. " after "
              .. tostring(entry.tries)
              .. " attempts",
            vim.log.levels.ERROR
          )
        end)
      end
    end
  end
  lane_post(lane_name("content", path), {
    url = url,
    body = entry.markdown,
    cb = on_exit,
    supersedes = true,
    on_drop = function()
      if M._pending[path] == entry then
        M._pending[path] = nil
      end
    end,
  })
end

-- Public: send markdown to server.
-- Non-blocking; retries on failure with exponential backoff.
---@param path string absolute file path (used as key)
---@param markdown string file content
---@param opts table|nil { max_retries?: integer, immediate?: boolean }
---@return nil
function M.send_markdown(path, markdown, opts)
  opts = opts or {}
  if type(path) ~= "string" or type(markdown) ~= "string" or not may_push() then
    return
  end

  if opts.immediate then
    -- Through the room's content lane: a full text supersedes whatever of the
    -- room is still queued, and it cannot overtake the post already in flight.
    local function on_exit(code, stdout_lines, stderr_lines)
      if code == 0 then
        vim.schedule(function()
          local body = stdout_lines and table.concat(stdout_lines, "\n"):sub(1, 200) or "(empty body)"
          log.debug("immediate post success -> " .. body, nil, "ws_client", true)
        end)
      else
        vim.schedule(function()
          if stderr_lines and #stderr_lines > 0 then
            notify(
              "[mdview.ws_client] immediate post stderr: " .. table.concat(stderr_lines, "\n"),
              vim.log.levels.ERROR
            )
          else
            notify("[mdview.ws_client] immediate post failed for " .. path, vim.log.levels.ERROR)
          end
        end)
      end
    end
    lane_post(
      lane_name("content", path),
      { url = update_url_for(path), body = markdown, cb = on_exit, supersedes = true }
    )
    return
  end

  -- Coalesce rapid updates in _pending queue
  M._pending[path] = {
    markdown = markdown,
    tries = 0,
    max_retries = opts.max_retries or transport().max_retries,
  }

  try_send_pending(path)
end

-- Public: send the current cursor line + total line count for `path`'s
-- preview, so the browser tab can scroll to follow (nvim-to-browser half of
-- bidirectional scrolling). Fire-and-forget — no retry queue, since a scroll
-- position is a frequently-superseded transient signal, not durable content;
-- if one ping is lost the next cursor move corrects it.
---@param path string
---@param line integer # 1-based current cursor line
---@param total integer # total line count in the buffer
---@param viewfrac number|nil # desired 0..1 vertical position of the line in the browser viewport
---@param col integer|nil # 0-based byte column of the cursor (for the cursor caret)
function M.send_scroll(path, line, total, viewfrac, col)
  if type(path) ~= "string" or path == "" or not may_push() then
    return
  end
  local body = tostring(line) .. "/" .. tostring(total)
  -- col rides in the 4th field, which requires the 3rd (viewfrac) to be
  -- present as a placeholder so positions line up on the client.
  if type(viewfrac) == "number" then
    body = body .. "/" .. ("%.4f"):format(viewfrac)
  elseif type(col) == "number" then
    body = body .. "/0"
  end
  if type(col) == "number" then
    body = body .. "/" .. tostring(col)
  end
  -- Through a lane per room: an older position landing after a newer one
  -- would jump the tab back. Each position is the whole state, so a queued
  -- one is superseded -- holding `j` costs two POSTs, not one per line.
  lane_post(lane_name("scroll", path), { url = scroll_url_for(path), body = body, supersedes = true })
  -- The tabs of other display languages show the same lines: they scroll with it.
  for _, follower in ipairs(require("mdview.core.lang_rooms").followers(path)) do
    lane_post(lane_name("scroll", follower), { url = scroll_url_for(follower), body = body, supersedes = true })
  end
end

-- ---------------------------------------------------------------------------
-- Opt-in line-diff transport (experimental.line_diff). Full snapshots go via
-- /update (stored as the relay's LastPayload so late-joiners get whole text);
-- incremental diffs go via /diff (ephemeral). Both are \x03-tagged JSON
-- envelopes carrying a monotonic version so the client (src/client/render/
-- diffDoc.ts) can apply diffs in order and resync from a full on any mismatch.
-- ---------------------------------------------------------------------------

-- Force a full snapshot at least this often so a client that dropped/reordered
-- a diff (and desynced) self-heals within a bounded number of edits.
local FULL_EVERY = 25

-- Per room-key transport state for the diff path.
M._diff_ver = {} -- last version number sent for a key
M._diff_last = {} -- last full line array sent for a key (diff basis)
M._diff_since = {} -- diffs sent since the last full for a key

--- Reset the diff-transport bookkeeping for one key (or all when key is nil),
--- so the next send for it starts with a fresh full snapshot. Called on stop
--- and whenever the previewed document changes rooms.
---@param key string|nil
---@return nil
function M.reset_diff_state(key)
  if key then
    M._diff_ver[key] = nil
    M._diff_last[key] = nil
    M._diff_since[key] = nil
  else
    M._diff_ver = {}
    M._diff_last = {}
    M._diff_since = {}
  end
end

---@internal
---@return boolean
local function line_diff_enabled()
  local ok, exp = pcall(function()
    return require("mdview.config").defaults.experimental
  end)
  return ok and type(exp) == "table" and exp.line_diff == true
end

-- Public: send the current content of `key`'s room as `lines`. With
-- experimental.line_diff off this is a plain full-text push (unchanged wire
-- format). With it on, sends a versioned full snapshot when needed (first send,
-- forced, or every FULL_EVERY edits) and a minimal line diff otherwise.
---@param key string # room key (normalized path)
---@param lines string[] # current buffer lines
---@param opts { full?: boolean }|nil
---@return nil
function M.send_content(key, lines, opts)
  opts = opts or {}
  if type(key) ~= "string" or key == "" or not may_push() then
    return
  end
  lines = lines or {}

  if not line_diff_enabled() then
    -- legacy path: push the whole document as raw text (unchanged wire format)
    M.send_markdown(key, table.concat(lines, "\n"), { immediate = true })
    return
  end

  local ver = M._diff_ver[key]
  local last = M._diff_last[key]
  local since = M._diff_since[key] or 0
  local force_full = opts.full == true or ver == nil or last == nil or since >= FULL_EVERY

  if force_full then
    local nv = (ver or 0) + 1
    local env = "\3" .. vim.json.encode({ t = "f", v = nv, text = table.concat(lines, "\n") })
    M.send_markdown(key, env, { immediate = true }) -- via /update -> LastPayload
    M._diff_ver[key] = nv
    M._diff_last[key] = lines
    M._diff_since[key] = 0
    return
  end

  local edit = require("mdview.utils.line_diff")(last, lines)
  if not edit then
    return -- no change
  end
  local nv = ver + 1
  local env = "\3" .. vim.json.encode({ t = "d", v = nv, base = ver, edits = { edit } })
  -- via /diff (ephemeral). Same lane as the room's fulls: a diff builds on the
  -- version before it, so it must neither overtake that one nor be overtaken.
  lane_post(lane_name("content", key), { url = diff_url_for(key), body = env })
  M._diff_ver[key] = nv
  M._diff_last[key] = lines
  M._diff_since[key] = since + 1
end

-- Public: tell the preview tab(s) of `key`'s room which document is now shown
-- (`doc_path`), so the client can maintain browser history for Back/Forward.
-- Fire-and-forget; sent only when the previewed document actually changes.
---@param key string # room key the tab watches
---@param doc_path string # absolute path of the now-previewed document
---@return nil
function M.send_doc(key, doc_path)
  if type(key) ~= "string" or key == "" or type(doc_path) ~= "string" or doc_path == "" or not may_push() then
    return
  end
  -- FIFO lane, nothing superseded: every switch is a history entry of its
  -- own, and two quick switches must not arrive swapped.
  lane_post(lane_name("doc", key), { url = doc_url_for(key), body = doc_path })
end

-- Control objects are partial (`{"zoom":1.2}` says nothing about the cursor),
-- so queued ones are sent in order, none dropped -- except a selection: a
-- `{"selection":…}` alone is the whole selection state, so a newer one replaces
-- a still-queued older one (a drag in visual mode would otherwise queue up).
---@param json string
---@return string|nil
local function control_merge_key(json)
  local ok, obj = pcall(vim.json.decode, json)
  if ok and type(obj) == "table" and obj.selection ~= nil and next(obj, next(obj)) == nil then
    return "selection"
  end
  return nil
end

--- Decode the answer of POST /control: the join numbers of the tabs that got
--- the control. nil when the body is no such answer (a relay before v0.4.16
--- answers 204 without one, a refused body is a line of text).
---@param lines string[]|nil
---@return integer[]|nil
function M.parse_control_answer(lines)
  local body = table.concat(lines or {}, "\n")
  if body == "" then
    return nil
  end
  local ok, answer = pcall(vim.json.decode, body)
  if not ok or type(answer) ~= "table" or type(answer.tabs) ~= "table" then
    return nil
  end
  local tabs = {}
  for _, seq in ipairs(answer.tabs) do
    if type(seq) == "number" then
      tabs[#tabs + 1] = seq
    end
  end
  return tabs
end

---@class mdview.ws_client.ControlOpts
---@field after integer|nil # only the tabs that joined after this join number get it (see tab_status)
---@field on_answer fun(tabs: integer[]|nil)|nil # the tabs that got it; {} when the POST failed, nil when the relay did not say
---@field on_drop fun()|nil # a newer control replaced it before it was sent

-- Public: push a live preview-control update (a small JSON string, e.g.
-- '{"cursor":"caret"}' or '{"zoom":1.2}') to `key`'s room, so runtime commands
-- change the open tab without a reload. Fire-and-forget — a control update is a
-- transient signal; if one is lost the next command (or a reopen with the URL
-- params) corrects it. `opts` is for adapter/control, which sends a control
-- again for a tab that missed it.
---@param key string # room key the tab watches
---@param json string # a small JSON control object
---@param opts mdview.ws_client.ControlOpts|nil
---@return nil
function M.send_control(key, json, opts)
  if type(key) ~= "string" or key == "" or type(json) ~= "string" or json == "" then
    return
  end
  opts = opts or {}
  local url = control_url_for(key)
  if type(opts.after) == "number" then
    url = url .. "&after=" .. ("%d"):format(opts.after)
  end
  local on_answer = opts.on_answer
  lane_post(lane_name("control", key), {
    url = url,
    body = json,
    merge_key = control_merge_key(json),
    on_drop = opts.on_drop,
    cb = on_answer and function(code, stdout_lines)
      on_answer(code == 0 and M.parse_control_answer(stdout_lines) or {})
    end,
  })
end

--- Public: push the buffer's own fenced-code highlighting to `key`'s room, so
--- the preview can paint code blocks with exactly what Neovim shows
--- (browser.highlighter = "nvim"). `json` is the payload built by
--- mdview.core.fence_spans; pass nil to tell the tab there is nothing to paint,
--- which drops it back to its own JavaScript highlighter.
---
--- Fire-and-forget, but NOT ephemeral on the relay's side: it stores the last
--- one per room and replays it to a joining tab, so a reload does not show the
--- document unhighlighted until the next edit.
---@param key string # room key the tab watches
---@param json string|nil # the fence-highlight payload, or nil for "nothing to paint"
---@return nil
function M.send_spans(key, json)
  if type(key) ~= "string" or key == "" or not may_push() then
    return
  end
  -- Through a lane per room: the relay stores the last spans and replays them
  -- to joining tabs, so an older payload overtaking a newer one would paint
  -- code blocks wrong until the next edit. A payload is the whole state.
  local body = json or "null"
  lane_post(lane_name("spans", key), { url = spans_url_for(key), body = body, supersedes = true })
  -- The fences are the buffer's and no line moves in a translation: the tabs of other languages paint the same spans.
  for _, follower in ipairs(require("mdview.core.lang_rooms").followers(key)) do
    lane_post(lane_name("spans", follower), { url = spans_url_for(follower), body = body, supersedes = true })
  end
end

--- Public: push the spotlight-mirror state (spotlight.nvim's whole-file
--- highlights and their colors, built by mdview.core.spotlight_mirror) to the
--- relay, which fans it out to every preview tab and remembers it for tabs that
--- join or reload later.
---
--- Unlike every other sidecar this takes no room key: the spotlights belong to
--- the editor, not to a document, and apply to whatever each tab is showing.
---
--- `cb` reports whether the relay took it. a POST reports code 0 on an HTTP error
--- too, so success is "exit 0 AND an empty body" -- a relay older than the
--- `/spotlight` route answers its static file server's "404 page not found",
--- which the caller reports once as the actionable thing it is.
---@param json string # the encoded Mdview.SpotlightPayload
---@param cb fun(ok: boolean, err: string|nil)|nil
---@return nil
function M.send_spotlight(json, cb)
  cb = cb or function() end
  if type(json) ~= "string" or json == "" then
    cb(false, "empty payload")
    return
  end
  local port = vim.g.mdview_server_port or DEFAULT_PORT
  local token = require("mdview.core.state").get_token() or ""
  local url = relay_url.base(port) .. "/spotlight?token=" .. uri.encode(token)
  local epoch = M._epoch
  http_post_nonblocking(url, json, function(code, stdout_lines, stderr_lines)
    if code ~= 0 and epoch ~= M._epoch then
      code, stdout_lines = 0, nil -- the session ended while this was out
    end
    if code == 0 and not stdout_lines then
      cb(true, nil)
      return
    end
    local detail =
      table.concat(stdout_lines or stderr_lines or { "POST failed, code " .. tostring(code) }, " "):sub(1, 200)
    cb(false, detail)
  end)
end

-- How long one keycast POST may take (the relay is local).
M.KEYS_MAX_TIME_S = 2

-- Public: send a keycast batch (JSON, e.g. {"text":":w<CR>"}) to every tab
-- (/keys, no room key: the keys are the editor's). It goes through a lane of its
-- own: at most one POST in flight, and a newer batch replaces the one waiting
-- (each carries the whole line), so a held key costs one POST at a time, never
-- a pile of them, and an older line never overtakes a newer one. The typed keys
-- go over the connection only, never into a temp file, with a limit of
-- KEYS_MAX_TIME_S. cb(ok, err) reports the outcome of a batch that was sent (a
-- replaced one gets no answer); err is the relay's answer or the connection's.
---@param json string
---@param cb? fun(ok: boolean, err: string|nil)
---@return nil
function M.send_keys(json, cb)
  cb = cb or function() end
  if type(json) ~= "string" or json == "" then
    cb(false, "empty payload")
    return
  end
  local port = vim.g.mdview_server_port or DEFAULT_PORT
  local token = require("mdview.core.state").get_token() or ""
  local url = relay_url.base(port) .. "/keys?token=" .. uri.encode(token)
  lane_post("keys", {
    url = url,
    body = json,
    supersedes = true,
    max_time = M.KEYS_MAX_TIME_S,
    cb = function(code, stdout_lines, stderr_lines)
      if code == 0 and not stdout_lines then
        cb(true, nil)
        return
      end
      local detail =
        table.concat(stdout_lines or stderr_lines or { "POST failed, code " .. tostring(code) }, " "):sub(1, 200)
      cb(false, detail)
    end,
  })
end

-- Public: ask every connected preview tab to close itself (the relay
-- broadcasts a close signal to all rooms; the client calls window.close()).
-- Used by :MDView stop so tabs opened in the OS default browser — which mdview
-- can't close via a process handle — close cooperatively.
--
-- Intentionally BLOCKING with a short timeout: it runs right before the relay
-- process is killed, so a fire-and-forget POST would race the shutdown and
-- usually lose. Waiting for the answer guarantees the relay broadcasts the
-- signal before it dies. Over a plain loopback connection (relay_http), not a
-- curl process: on Windows the process start alone froze `:MDView stop` for
-- 150-450 ms, the request itself takes milliseconds. Best-effort -- any failure
-- is swallowed (the tab just stays open, exactly as it did before this
-- feature). Without an announced port there is no relay of this session to ask
-- (a guess at the default port could close another instance's tabs).
---@return nil
function M.send_close()
  -- The tab that gets the signal stays, for the next session to take over.
  require("mdview.core.orphan_tab").remember(require("mdview.core.state").get_token(), vim.g.mdview_server_port)
  local port = vim.g.mdview_server_port
  if type(port) ~= "number" then
    return
  end
  local token = require("mdview.core.state").get_token() or ""
  pcall(
    require("mdview.adapter.relay_http").request_sync,
    port,
    "POST",
    "/close?token=" .. uri.encode(token),
    M.CLOSE_TIMEOUT_MS
  )
end

-- How long send_close waits for the relay (it was curl's --max-time 1).
M.CLOSE_TIMEOUT_MS = 1000

--- Decode the `tabs` list of a relay status answer (GET /attach); nil when the
--- body is no such answer.
---@param body string|nil
---@return string[]|nil
function M.parse_tab_rooms(body)
  if type(body) ~= "string" or body == "" then
    return nil
  end
  local ok, st = pcall(vim.json.decode, body)
  if not ok or type(st) ~= "table" or type(st.tabs) ~= "table" then
    return nil
  end
  local rooms = {}
  for _, room in ipairs(st.tabs) do
    if type(room) == "string" and room ~= "" then
      rooms[#rooms + 1] = room
    end
  end
  return rooms
end

-- Public: the rooms that have a connected preview tab, as the relay reports
-- them. Every relay answers `GET /attach` with its status (the shared relay
-- uses it as the heartbeat); without a `client` parameter the request is no
-- heartbeat and changes nothing. Non-blocking: `cb(rooms)` runs on the main
-- loop, `cb(nil)` when the relay gave no usable answer (an older
-- relay without the endpoint, no session).
---@param cb fun(rooms: string[]|nil)
---@return nil
function M.tab_rooms(cb)
  M.tab_status(function(rooms)
    cb(rooms)
  end)
end

--- Decode the `tabSeq` map of a relay status answer (GET /attach): the join
--- number of the newest tab of each room. nil when the body has none (a relay
--- before v0.4.16).
---@param body string|nil
---@return table<string, integer>|nil
function M.parse_tab_seqs(body)
  if type(body) ~= "string" or body == "" then
    return nil
  end
  local ok, st = pcall(vim.json.decode, body)
  if not ok or type(st) ~= "table" or type(st.tabSeq) ~= "table" then
    return nil
  end
  local seqs = {}
  for room, seq in pairs(st.tabSeq) do
    if type(room) == "string" and type(seq) == "number" then
      seqs[room] = seq
    end
  end
  return seqs
end

--- Public: parse_tab_seqs, read from the relay at once (waits up to
--- `timeout_ms`). adapter/control reads it before a tab is opened: asked
--- without waiting, the answer could come after the tab joined. `answered` is
--- false when the relay gave no answer (or this runs in a fast callback, where
--- it must not wait); `seqs` is nil also when the relay is older.
---@param timeout_ms integer
---@return table<string, integer>|nil seqs
---@return boolean answered
function M.tab_seqs_now(timeout_ms)
  local token = require("mdview.core.state").get_token()
  if type(token) ~= "string" or token == "" or vim.in_fast_event() then
    return nil, false
  end
  local port = vim.g.mdview_server_port or DEFAULT_PORT
  local ok, body = pcall(
    require("mdview.adapter.relay_http").request_sync,
    port,
    "GET",
    "/attach?token=" .. uri.encode(token),
    timeout_ms
  )
  if not ok or type(body) ~= "string" or M.parse_tab_rooms(body) == nil then
    return nil, false
  end
  return M.parse_tab_seqs(body), true
end

-- Public: tab_rooms, and the join number of each room's newest tab
-- (parse_tab_seqs), from one GET /attach. `cb(nil, nil)` when the relay gave no
-- usable answer; `seqs` is nil also when the relay is older.
---@param cb fun(rooms: string[]|nil, seqs: table<string, integer>|nil)
---@return nil
function M.tab_status(cb)
  local token = require("mdview.core.state").get_token()
  if type(token) ~= "string" or token == "" then
    cb(nil, nil)
    return
  end
  local port = vim.g.mdview_server_port or DEFAULT_PORT
  local url = relay_url.base(port) .. "/attach?token=" .. uri.encode(token)
  require("mdview.adapter.relay_http").get_async(url, 2000, function(code, lines)
    if code ~= 0 then
      cb(nil, nil)
      return
    end
    local body = table.concat(lines or {}, "\n")
    cb(M.parse_tab_rooms(body), M.parse_tab_seqs(body))
  end)
end

return M
