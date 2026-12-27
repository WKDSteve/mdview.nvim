---@module 'tests.nvim.theme_reopen_spec'
-- :MDView theme says "re-opened preview" only when a tab really was opened.

---@diagnostic disable: undefined-global, duplicate-set-field

local state = require("mdview.core.state")
local config = require("mdview.config")
local mdview = require("mdview")
local theme = require("mdview.bindings.usrcmds.theme")

local orig_notify, orig_open, orig_tab, messages, opened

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
  orig_notify, orig_open, orig_tab = vim.notify, mdview.open, config.defaults.open_preview_tab
  messages, opened = {}, 0
  vim.notify = function(msg)
    messages[#messages + 1] = tostring(msg)
  end
  config.defaults.open_preview_tab = false
  state.set_server({ stub = true })
  state.set_attached(true)
end)

after_each(function()
  vim.notify, mdview.open, config.defaults.open_preview_tab = orig_notify, orig_open, orig_tab
  state.set_server(nil)
  state.set_attached(false)
end)

describe("usrcmds.theme re-open message", function()
  it("does not claim a re-opened preview when opening failed", function()
    mdview.open = function()
      return false
    end
    theme.run("plain")
    assert.is_true(said("theme set to plain"))
    assert.is_false(said("re-opened preview"))
  end)

  it("does not claim it in tab-preview mode, which opens nothing", function()
    config.defaults.open_preview_tab = true
    mdview.open = function()
      opened = opened + 1
      return true
    end
    theme.run("plain")
    assert.are.equal(0, opened)
    assert.is_true(said("theme set to plain"))
    assert.is_false(said("re-opened preview"))
  end)

  it("says so when the preview was re-opened", function()
    mdview.open = function()
      return true
    end
    theme.run("plain")
    assert.is_true(said("re-opened preview"))
  end)
end)
