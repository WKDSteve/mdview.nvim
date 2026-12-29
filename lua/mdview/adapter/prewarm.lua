---@module 'mdview.adapter.prewarm'
-- Start the relay binary once on a thread of its own, before the editor spawns it for real.
--
-- On Windows `uv.spawn` is a synchronous CreateProcess, and the first launch of a binary waits there for the
-- real-time protection to have looked at the file: 2 to 2.3 s on a machine with an EDR, up to 33 s in its telemetry,
-- and 10 ms for every launch after it. That first launch happens here, off the editor thread (`<binary> -h`, which
-- prints its usage and ends); the spawn that follows finds the file known.

local uv = vim.uv or vim.loop

local M = {}

-- How long a start waits for the warm-up before it goes on without it.
M.timeout_ms = 60000

-- Test seam: true or false stands in for "this is worth doing here".
---@type boolean|nil
M._wanted = nil

-- The run that is waiting, if any; `cancel()` and the end of a run clear it.
---@type { done: fun(ok: boolean), timer: uv.uv_timer_t|nil }|nil
local current = nil

--- Only where the first launch blocks and somebody sees it: Windows with a UI. A headless editor (specs, scripts)
--- keeps the synchronous start.
---@return boolean
function M.wanted()
  if M._wanted ~= nil then
    return M._wanted
  end
  return require("mdview.helper.is_windows")() and #vim.api.nvim_list_uis() > 0
end

---@return boolean
function M.pending()
  return current ~= nil
end

---@param run table
---@param ok boolean
local function finish(run, ok)
  if current ~= run then
    return
  end
  current = nil
  if run.timer then
    run.timer:stop()
    run.timer:close()
    run.timer = nil
  end
  vim.schedule(function()
    run.done(ok)
  end)
end

--- Give up a waiting start: its `done` is called with `false`.
---@return nil
function M.cancel()
  if current then
    finish(current, false)
  end
end

--- Runs on the new thread: no upvalues, only what libuv hands over.
---@param path string
---@param signal uv.uv_async_t
local function launch(path, signal)
  pcall(function()
    local luv = require("luv")
    local handle
    ---@diagnostic disable-next-line: missing-fields
    handle = luv.spawn(path, { args = { "-h" }, stdio = { nil, nil, nil }, hide = true }, function()
      handle:close()
    end)
    if handle then
      luv.run()
    end
  end)
  signal:send()
end

--- Launch `path` once off the editor thread, then call `done(true)` on the editor thread. `done(true)` also when
--- the launch failed or took longer than `timeout_ms`: the real spawn reports its own errors. `done(false)` only
--- after `cancel()`.
---@param path string|nil absolute path of the relay binary; nil skips the warm-up
---@param done fun(ok: boolean)
---@return nil
function M.run(path, done)
  local run = { done = done }
  current = run
  if not path then
    finish(run, true)
    return
  end

  local thread ---@type uv.luv_thread_t?
  local async ---@type uv.uv_async_t?
  async = uv.new_async(function()
    ---@cast async -nil
    ---@cast thread -nil
    async:close()
    thread:join()
    finish(run, true)
  end)
  -- luv takes the entry function first when there are no options (`uv.new_thread([options], entry, ...)`); the type
  -- knows the options form only.
  ---@diagnostic disable-next-line: param-type-mismatch
  thread = async and uv.new_thread(launch, path, async)
  if not thread then
    if async then
      async:close()
    end
    finish(run, true)
    return
  end

  run.timer = uv.new_timer()
  if run.timer then
    run.timer:start(M.timeout_ms, 0, function()
      finish(run, true)
    end)
  end
end

return M
