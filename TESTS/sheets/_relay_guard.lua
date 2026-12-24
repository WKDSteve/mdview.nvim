-- TESTS/sheets/_relay_guard.lua -- ends the detached relay of a `:MDView standalone` sheet when the sheet's editor is
-- gone. A red sheet never reaches its own last step, testing.nvim kills the editor (no VimLeavePre), and a relay that
-- outlives its editor by design would run on. Not a sheet; run with `nvim -l`:
--
--   _relay_guard.lua start <relay pid> <editor pid>   starts the guard on its own and ends
--   _relay_guard.lua watch <relay pid> <editor pid>   the guard: looks at both until one of them is gone
--
-- `start` is a process of its own so that the guard is no descendant of the editor: the kill takes its whole tree.
-- Only the one pid of the relay is ever ended, and only the pid the sheet's own editor was told.

local uv = vim.uv
local script = debug.getinfo(1, "S").source:sub(2)
local mode, relay, editor = arg[1], tonumber(arg[2]), tonumber(arg[3])
assert(relay and editor, "usage: _relay_guard.lua start|watch <relay pid> <editor pid>")

---@param pid integer
---@return boolean
local function alive(pid)
  return uv.kill(pid, 0) == 0
end

if mode == "start" then
  local args = { "-n", "-i", "NONE", "-u", "NONE", "-l", script, "watch", arg[2], arg[3] }
  local handle, err = uv.spawn(vim.v.progpath, { args = args, detached = true, hide = true }, function() end)
  assert(handle, "the relay guard did not start: " .. tostring(err))
  handle:unref()
  return
end

-- An hour at most: no sheet takes that long, and a guard must not stay behind itself.
for _ = 1, 3600 * 5 do
  if not alive(relay) then
    return
  end
  if not alive(editor) then
    uv.kill(relay, "sigterm")
    return
  end
  uv.sleep(200)
end
