---@module 'mdview.helper.write_report'
-- The one place that writes what the user asks for as a file: :MDView log export, breadcrumbs export and diagnose.
-- A path the user names may hold anything of theirs, so before a file that is there is replaced the user is asked;
-- the `!` of the command replaces it at once, and where nobody can answer it is refused. The default below
-- stdpath('log') is mdview's own file and is written anew each time.

local create_exclusive = require("lib.nvim.fs.create_exclusive")
local atomic = require("lib.nvim.fs.write.atomic")

local fn = vim.fn
local uv = vim.uv or vim.loop

---@class mdview.WriteReport.Opts
---@field force boolean|nil  # replace a file that is there
---@field ask boolean|nil    # ask before; without it, or without a UI, a file that is there is refused

--- What lies at `path`, to see whether it is still that when the question is answered.
---@param path string
---@return string|nil
local function identity(path)
  local s = uv.fs_stat(path)
  return s and ("%s:%d:%d:%d:%d.%d"):format(s.type, s.dev, s.ino, s.size, s.mtime.sec, s.mtime.nsec)
end

---@param path string|nil      # nil or "": `default_name` below stdpath('log')
---@param default_name string
---@param lines string[]
---@param opts mdview.WriteReport.Opts|nil
---@param on_done fun(written: string|nil, err: string|nil, cancelled: boolean|nil)  # before the call returns, unless a question is asked
return function(path, default_name, lines, opts, on_done)
  opts = opts or {}
  local force = opts.force
  if not path or path == "" then
    local dir = fn.stdpath("log")
    pcall(fn.mkdir, dir, "p")
    path, force = dir .. "/" .. default_name, true
  end
  -- absolute: the working directory may be another one by the time a question is answered
  local target = fn.fnamemodify(path, ":p")
  if fn.isdirectory(target) == 1 then
    return on_done(nil, ("cannot write %s: it is a folder"):format(path))
  end
  local parent = fn.fnamemodify(target, ":h")
  if fn.isdirectory(parent) == 0 then
    return on_done(nil, ("cannot write %s: there is no folder %s"):format(path, parent))
  end

  local text = table.concat(lines, "\n") .. "\n"
  local function finish(ok, err)
    if ok then
      on_done(path)
    else
      on_done(nil, ("cannot write %s: %s"):format(path, tostring(err)))
    end
  end
  if force then
    return finish(atomic(target, text))
  end

  local ok, err = create_exclusive(target, text)
  if ok or not create_exclusive.is_exists(err) then
    return finish(ok, err)
  end
  if not opts.ask or #vim.api.nvim_list_uis() == 0 then
    return on_done(nil, ("%s exists and was not overwritten (to overwrite: :MDView!, Lua: force = true)"):format(path))
  end
  local asked_about = identity(target)
  require("lib.nvim.ui.dialog").ask({
    question = ("%s exists.\nOverwrite it?"):format(path),
    default = 2,
    kind = "danger",
    on_answer = function(yes)
      if not yes then
        on_done(nil, "cancelled, " .. path .. " is as it was", true)
      elseif identity(target) ~= asked_about then
        on_done(nil, path .. " has changed since the question and was not overwritten")
      else
        finish(atomic(target, text))
      end
    end,
  })
end
