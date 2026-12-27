---@module 'tests.nvim.standalone_unsaved_spec'
-- :MDView standalone <file> warns about unsaved changes of that file's buffer, also when another buffer is current.
-- The probe, the spawn and the binary/bundle lookups are stubbed -- no process starts.

---@diagnostic disable: undefined-global, duplicate-set-field

local standalone = require("mdview.bindings.usrcmds.standalone")
local detached = require("mdview.adapter.detached")
local server_args = require("mdview.adapter.server_args")
local display = require("mdview.core.display")
local ui_reset = require("TESTS.nvim.helpers.ui_reset")

local saved, messages, spawned, root

local function stub(tbl, key, value)
  saved[#saved + 1] = { tbl, key, tbl[key] }
  tbl[key] = value
end

---@param needle string
---@return boolean
local function said(needle)
  for _, m in ipairs(messages) do
    if m:find(needle, 1, true) then
      return true
    end
  end
  return false
end

before_each(function()
  ui_reset.snapshot()
  saved, messages, spawned = {}, {}, 0
  stub(vim, "notify", function(msg)
    messages[#messages + 1] = tostring(msg)
  end)
  stub(display, "active", function()
    return false
  end)
  stub(detached, "spawn", function()
    spawned = spawned + 1
    return 4242
  end)
  stub(server_args, "local_built_binary", function()
    return "/fake/unsaved-spec/mdview-server"
  end)
  stub(server_args, "resolve_web_root", function()
    return "/fake/web", nil, "local"
  end)
  stub(server_args, "warn_mismatch_once", function() end)
  stub(vim, "system", function(_, _, on_exit)
    on_exit({ code = 2, stdout = "", stderr = "  -watch string\n" })
  end)
  root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  vim.fn.writefile({ "a" }, root .. "/notes.md")
end)

after_each(function()
  for i = #saved, 1, -1 do
    local tbl, key, old = unpack(saved[i])
    tbl[key] = old
  end
  ui_reset.restore()
  vim.fn.delete(root, "rf")
end)

local function run()
  standalone.run(root .. "/notes.md", true)
  vim.wait(1000, function()
    return spawned > 0
  end, 10)
end

---@param modified boolean
local function load_in_background(modified)
  local buf = vim.fn.bufadd(root .. "/notes.md")
  vim.fn.bufload(buf)
  if modified then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "changed" })
  end
  assert.is_true(vim.api.nvim_get_current_buf() ~= buf)
end

describe("standalone.run and unsaved changes", function()
  it("warns for a modified buffer that is not the current one", function()
    load_in_background(true)
    run()
    assert.are.equal(1, spawned)
    assert.is_true(said("unsaved changes"))
  end)

  it("does not warn when that buffer is saved", function()
    load_in_background(false)
    run()
    assert.are.equal(1, spawned)
    assert.is_false(said("unsaved changes"))
  end)
end)
