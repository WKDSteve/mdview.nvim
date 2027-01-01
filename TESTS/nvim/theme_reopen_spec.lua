---@module 'tests.nvim.theme_reopen_spec'
-- :MDView theme changes the open tab, and says "re-opened preview" only when a
-- tab really was opened.

---@diagnostic disable: undefined-global, duplicate-set-field

local state = require("mdview.core.state")
local config = require("mdview.config")
local mdview = require("mdview")
local theme = require("mdview.bindings.usrcmds.theme")

local ws = require("mdview.adapter.ws_client")
local control = require("mdview.adapter.control")
local features = require("mdview.core.features")
local target = require("mdview.helper.target_key")

local orig_notify, orig_open, orig_tab, messages, opened
local real =
  { rooms = ws.tab_rooms, broadcast = control.broadcast, available = features.available, key = target.resolve }
local rooms, sent, live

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
  rooms, sent, live = {}, {}, true
  ws.tab_rooms = function(cb)
    cb(rooms)
  end
  control.broadcast = function(fields)
    sent[#sent + 1] = fields.theme
    return true
  end
  features.available = function()
    return live
  end
  target.resolve = function()
    return "room"
  end
  mdview.open = function()
    opened = opened + 1
    return true
  end
  state.set_server({ stub = true })
  state.set_attached(true)
end)

after_each(function()
  vim.notify, mdview.open, config.defaults.open_preview_tab = orig_notify, orig_open, orig_tab
  ws.tab_rooms, control.broadcast, features.available, target.resolve =
    real.rooms, real.broadcast, real.available, real.key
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

  it("changes the open tab instead of opening one", function()
    rooms = { "room" }
    theme.run("plain-dark")
    assert.are.same({ "plain-dark" }, sent)
    assert.are.equal(0, opened)
    assert.is_true(said("theme set to plain-dark"))
  end)

  it("opens the preview anew when its tab is gone, the relay does not say, or the client is too old", function()
    rooms = { "another" }
    theme.run("plain")
    rooms = nil
    theme.run("plain")
    rooms, live = { "room" }, false
    theme.run("plain")
    assert.are.equal(3, opened)
    assert.are.same({}, sent)
  end)

  it("shows the later of two quick changes, whichever answer comes first", function()
    local answers = {}
    ws.tab_rooms = function(cb)
      answers[#answers + 1] = cb
    end
    theme.run("plain")
    theme.run("tokyonight")
    answers[2]({ "room" })
    answers[1]({ "room" })
    assert.are.same({ "tokyonight" }, sent)
  end)
end)
