---@module 'mdview.helper.stop_job'
--- Stop a running job without ending processes that have nothing to do with it.
---
--- On Windows Neovim's `jobstop` ends every process whose parent pid equals the job's, without comparing start
--- times, so it also takes a stranger along whose dead parent had that pid before. There only the job's own process is
--- killed; a browser's helper processes end by themselves once their main process is gone.

---@param job integer
return function(job)
  if vim.fn.has("win32") == 0 then
    pcall(vim.fn.jobstop, job)
    return
  end
  -- A job that already ended has no pid to ask for: nothing to stop then.
  local ok, pid = pcall(vim.fn.jobpid, job)
  if ok and pid and pid > 0 then
    (vim.uv or vim.loop).kill(pid, "sigkill")
  end
end
