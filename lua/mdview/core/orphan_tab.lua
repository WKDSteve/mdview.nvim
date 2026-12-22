---@module 'mdview.core.orphan_tab'
-- Reuse of the preview tab of an ended session (`browser.reuse_orphan_tab`).
--
-- When a session ends, its tab stays and waits for the next relay on the same
-- port. What this module keeps across sessions (and Neovim instances) are two
-- hashes of the ended session's token, never the token: an id the waiting tab
-- names itself by, and the key the new URL is encrypted with for it. The next
-- `:MDView start` hands both to its relay (native/server/handoff.go).

local uv = vim.uv or vim.loop
local uri = require("mdview.helper.uri")

local M = {}

-- How long a tab waits (src/client/render/orphan.ts).
local KEEP_SECONDS = 30 * 60
local KEEP_ENTRIES = 8
-- How long `:MDView start` waits for a waiting tab to show up.
local CLAIM_MS = 1000
local RETRY_MS = 150

---@return string
function M.file()
  return vim.fn.stdpath("state") .. "/mdview/orphan_tabs"
end

---@return boolean
function M.enabled()
  local browser = require("mdview.config.browser").defaults
  if browser.reuse_orphan_tab == false or browser.open_mode == "isolated" then
    return false
  end
  -- A release without the fixed handover must not use the old one.
  local ok, missing = pcall(require("mdview.core.features").missing)
  for _, feature in ipairs(ok and missing or {}) do
    if feature.id == "tab_reuse" then
      return false
    end
  end
  return true
end

---@internal
---@return { id: string, key: string, time: integer, port: integer }[]
local function read()
  local list = {}
  local ok, lines = pcall(vim.fn.readfile, M.file())
  if not ok then
    return list
  end
  local now = os.time()
  for _, line in ipairs(lines) do
    local id, key, time, port = line:match("^(%x+) (%x+) (%d+) (%d+)$")
    if id and now - tonumber(time) <= KEEP_SECONDS then
      list[#list + 1] = { id = id, key = key, time = tonumber(time), port = tonumber(port) }
    end
  end
  return list
end

--- The session with `token` on `port` ends: its tab may be taken over.
---@param token string|nil
---@param port integer|nil
---@return nil
function M.remember(token, port)
  if not M.enabled() or type(token) ~= "string" or token == "" or type(port) ~= "number" then
    return
  end
  local id = vim.fn.sha256("id:" .. token)
  local list = {}
  for _, e in ipairs(read()) do
    if e.id ~= id then
      list[#list + 1] = e
    end
  end
  list[#list + 1] = { id = id, key = vim.fn.sha256("key:" .. token), time = os.time(), port = port }
  local lines = {}
  for i = math.max(1, #list - KEEP_ENTRIES + 1), #list do
    lines[#lines + 1] = ("%s %s %d %d"):format(list[i].id, list[i].key, list[i].time, list[i].port)
  end
  pcall(vim.fn.mkdir, vim.fn.fnamemodify(M.file(), ":h"), "p")
  pcall(vim.fn.writefile, lines, M.file())
  -- The keys are for this user only (no effect on Windows, whose profile is).
  pcall(uv.fs_chmod, M.file(), tonumber("600", 8))
end

--- `id.key` of the ended sessions whose tab could be waiting on `port`.
---@param port integer
---@return string[]
function M.candidates(port)
  local list = {}
  for _, e in ipairs(read()) do
    if e.port == port then
      list[#list + 1] = e.id .. "." .. e.key
    end
  end
  return list
end

--- Offer the new preview `url` to a waiting tab. `done(true)` when one took it,
--- `done(false)` at once when none can be waiting, else after about a second.
---@param port integer
---@param token string
---@param url string # the full preview URL of this session
---@param done fun(taken: boolean)
---@return nil
function M.claim(port, token, url, done)
  local accept = M.enabled() and M.candidates(port) or {}
  local query = url:match("%?.*$")
  if #accept == 0 or not query then
    done(false)
    return
  end
  local target = ("/handoff?token=%s&accept=%s&url=%s"):format(
    uri.encode(token, "rfc2396"),
    table.concat(accept, ","),
    uri.encode(query, "rfc2396")
  )
  local started = uv.now()
  local state = require("mdview.core.state")
  local session = state.get_token()
  local function ask()
    -- Stopped (or restarted) while waiting: nobody wants a tab for it now.
    if state.get_token() ~= session then
      return
    end
    local body = require("mdview.adapter.relay_http").request_sync(port, "POST", target, 500)
    local ok, answer = pcall(vim.json.decode, body or "")
    if ok and type(answer) == "table" then
      if answer.taken == true then
        done(true)
        return
      end
      uv.update_time()
      if uv.now() - started < CLAIM_MS then
        vim.defer_fn(ask, RETRY_MS)
        return
      end
    end
    -- No usable answer: a relay without the route, or none at all.
    done(false)
  end
  ask()
end

return M
