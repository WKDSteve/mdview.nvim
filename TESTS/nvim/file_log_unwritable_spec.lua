---@module 'tests.nvim.file_log_unwritable_spec'
-- :MDView file-log must not report "ON" for a path nothing can be written to.

---@diagnostic disable: undefined-global, duplicate-set-field

local log = require("mdview.adapter.log")
local file_log = require("mdview.bindings.usrcmds.file_log")

local orig_notify, messages, root

---@param needle string
---@return boolean
local function said(needle)
  vim.wait(200, function()
    return #messages > 0
  end, 10)
  for _, m in ipairs(messages) do
    if m:find(needle, 1, true) then
      return true
    end
  end
  return false
end

before_each(function()
  orig_notify = vim.notify
  messages = {}
  vim.notify = function(msg)
    messages[#messages + 1] = tostring(msg)
  end
  root = vim.fn.tempname()
  vim.fn.mkdir(root .. "/folder", "p")
  assert(io.open(root .. "/file", "w")):close()
end)

after_each(function()
  log.set_file_log(false)
  log.set_file_log_path(nil)
  vim.notify = orig_notify
  vim.fn.delete(root, "rf")
end)

describe("usrcmds.file_log with a path that cannot be written", function()
  it("on <folder> stays off and says why", function()
    file_log.on(root .. "/folder")
    assert.is_false((log.file_log_state()))
    assert.is_true(said("cannot write"))
    assert.is_false(said("file logging ON"))
  end)

  it("on <path below a file> stays off", function()
    file_log.on(root .. "/file/x.log")
    assert.is_false((log.file_log_state()))
    assert.is_true(said("cannot write"))
  end)

  it("path <folder> while on switches off instead of reporting ON", function()
    file_log.on(root .. "/ok.log")
    messages = {}
    file_log.path(root .. "/folder")
    assert.is_false((log.file_log_state()))
    assert.is_true(said("cannot write"))
  end)

  it("on <new folder/file> still switches on", function()
    file_log.on(root .. "/new/dir/x.log")
    assert.is_true((log.file_log_state()))
    assert.is_true(said("file logging ON"))
  end)
end)
