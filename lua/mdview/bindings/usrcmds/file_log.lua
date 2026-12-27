---@module 'mdview.bindings.usrcmds.file_log'
-- Action behind :MDView file-log — toggles mdview's *persistent* log file (the
-- relay stdout capture in mdview.adapter.log) at runtime, and points it at a
-- path.
--
-- File logging is opt-in and off by default (config `file_log`), so a plain
-- :MDView start never writes anything to disk. When enabled, output goes to
-- `file_log_path` — by default `stdpath("log")/mdview/relay-<timestamp>.log`,
-- never a `logs/` directory in the current working directory.
--
-- Usage:
--   :MDView file-log                 toggle, then report the state
--   :MDView file-log on|off          set explicitly
--   :MDView file-log on <path>       enable and write to <path>
--   :MDView file-log path <path>     set the path (leaves on/off untouched)
--   :MDView file-log path default    fall back to config / the built-in default
--   :MDView file-log status          report without changing anything

local notify = require("lib.nvim.notify").create("").notify
local expand_path = require("lib.nvim.cross.fs.expand_path")

local M = {}

--- What a log of mdview starts with: every chunk handed to `mdview.adapter.log` carries a prefix. Later lines of a
--- chunk have none, so only the head of the file tells.
local LOG_HEAD = "[mdview"

--- Whether `path` holds something that is not a log of mdview: nothing is appended to such a file. A missing or an
--- empty file is free.
---@internal
---@param path string
---@return boolean
local function is_foreign(path)
  local fd = io.open(path, "rb")
  if not fd then
    return false
  end
  local head = fd:read(#LOG_HEAD)
  fd:close()
  return head ~= nil and head ~= "" and head ~= LOG_HEAD
end

--- Refuse a path the user named that holds something else; state and file stay as they are.
---@internal
---@param path string
---@return boolean refused
local function refused(path)
  if not is_foreign(path) then
    return false
  end
  notify(
    ("[mdview] file logging not changed: %s is not an mdview log and is left as it is"):format(path),
    vim.log.levels.ERROR
  )
  return true
end

--- Can lines be appended to `path`? The writer runs in the relay's output callback and says nothing without
--- `debug`, so a path that cannot be written has to be found out here.
---@internal
---@param path string
---@return boolean ok, string|nil err
local function writable(path)
  if is_foreign(path) then
    return false, "it is not an mdview log"
  end
  pcall(vim.fn.mkdir, vim.fs.dirname(path), "p")
  local fd, err = io.open(path, "a")
  if not fd then
    return false, err
  end
  fd:close()
  return true
end

--- Report the state; `check` (after a change) takes file logging back when nothing can be written.
---@internal
---@param enabled boolean
---@param path string
---@param check boolean|nil
---@return nil
local function report(enabled, path, check)
  if enabled and check then
    local ok, err = writable(path)
    if not ok then
      require("mdview.adapter.log").set_file_log(false)
      notify(
        ("[mdview] file logging stays OFF: cannot write %s (%s)"):format(path, tostring(err)),
        vim.log.levels.ERROR
      )
      return
    end
  end
  if enabled then
    notify("[mdview] file logging ON -> " .. path, vim.log.levels.INFO)
  else
    notify("[mdview] file logging OFF (path: " .. path .. ")", vim.log.levels.INFO)
  end
end

-- Expand `~`/`$VAR` and resolve relative paths to absolute *here*, where
-- vim.fn.* is safe — mdview.adapter.log reads the path from the relay's
-- stdout callback (a fast event context) and can't expand it itself.
-- Resolving also means a relative path is pinned to the cwd at the time the
-- command ran, rather than silently following later :cd's.
--
-- expand_path(), not vim.fn.expand(): this is a user-typed :MDView argument,
-- and vim.fn.expand() runs a backtick span through &shell and resolves
-- `%`/`#`/`<cfile>` to buffer state the user did not ask for (SEC-34).
---@internal
---@param path string
---@return string
local function absolute(path)
  return vim.fn.fnamemodify(expand_path(path), ":p")
end

--- :MDView file-log on [path]
---@param path string|nil
function M.on(path)
  local log = require("mdview.adapter.log")
  if path and path ~= "" then
    local target = absolute(path)
    if refused(target) then
      return
    end
    log.set_file_log_path(target)
  end
  local enabled, target = log.set_file_log(true)
  report(enabled, target, true)
end

--- :MDView file-log off
function M.off()
  report(require("mdview.adapter.log").set_file_log(false))
end

--- :MDView file-log toggle (also the bare :MDView file-log default)
function M.toggle()
  local enabled, path = require("mdview.adapter.log").toggle_file_log()
  report(enabled, path, true)
end

--- :MDView file-log status
function M.status()
  report(require("mdview.adapter.log").file_log_state())
end

--- :MDView file-log path [value]  — `value` is a path, "default", or omitted.
---@param value string|nil
function M.path(value)
  local log = require("mdview.adapter.log")
  if not value or value == "" then
    local _, current = log.file_log_state()
    notify("[mdview] file log path: " .. current, vim.log.levels.INFO)
  elseif value == "default" then
    report(log.set_file_log_path(nil))
  else
    local target = absolute(value)
    -- while logging is on, the next line would go into it
    if log.file_log_state() and refused(target) then
      return
    end
    local enabled, path = log.set_file_log_path(target)
    report(enabled, path, true)
  end
end

return M
