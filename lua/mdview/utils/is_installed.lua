---@module 'mdview.utils.is_installed'
--- Whether a program can be started by this plugin: `executable()`, without a file of the current folder.
---
--- `executable()` finds a bare name in the current folder on Windows, and `mdview.utils.start_argv` never starts that
--- file: counting it would pick a program whose start then fails. With a lib.nvim that does not have
--- `cross.executable.installed` yet, it is `executable()` as it is.

---@param name string  a program name, or a path
---@return boolean
return function(name)
  local ok, executable = pcall(require, "lib.nvim.cross.executable")
  if ok and type(executable.installed) == "function" then
    return executable.installed(name)
  end
  return vim.fn.executable(name) == 1
end
