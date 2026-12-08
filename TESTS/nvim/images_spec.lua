---@module 'tests.nvim.images_spec'
-- browser.images and :MDView images: the default, the control update, the toggle
-- order. What the tab does with the mode is TESTS/client/images.dom.test.ts, the
-- URL parameter is in launcher_url_spec.lua.

---@diagnostic disable: undefined-global, duplicate-set-field

local control = require("mdview.adapter.control")
local state = require("mdview.core.state")
local bcfg = require("mdview.config.browser")
local images = require("mdview.bindings.usrcmds.images")

local orig = { notify = vim.notify, send = control.send, value = bcfg.defaults.images }

-- Whether this machine has a local client build must not change what is said here
-- (features_spec.lua tests that warning).
local features = require("mdview.core.features")
local real_check = features.check

describe(":MDView images", function()
  local sent, messages

  before_each(function()
    features.check = function()
      return true
    end
    sent, messages = {}, {}
    vim.notify = function(msg)
      messages[#messages + 1] = msg
    end
    control.send = function(fields)
      sent[#sent + 1] = fields.images
      return true
    end
    bcfg.defaults.images = "inline"
    state.set_server({ pid = 1 })
  end)

  after_each(function()
    features.check = real_check
    state.set_server(nil)
    bcfg.defaults.images = orig.value
    vim.notify = orig.notify
    control.send = orig.send
  end)

  it("shows images inline by default", function()
    assert.are.equal("inline", orig.value)
  end)

  it("sets the mode, keeps it for the next tab and pushes it", function()
    images.run("collapsed")
    images.run("OFF")
    assert.same({ "collapsed", "off" }, sent)
    assert.are.equal("off", bcfg.defaults.images)
    assert.truthy(messages[2]:find("preview images: off", 1, true))
  end)

  it("toggles through the three modes, also without an argument", function()
    images.run("toggle")
    images.run(nil)
    images.run("toggle")
    assert.same({ "collapsed", "off", "inline" }, sent)
  end)

  it("leaves everything as it is for an unknown word", function()
    images.run("big")
    assert.same({}, sent)
    assert.are.equal("inline", bcfg.defaults.images)
    assert.truthy(messages[1]:find("inline, collapsed, off, toggle", 1, true))
  end)

  it("without a session says that it applies later", function()
    state.set_server(nil)
    images.run("off")
    assert.same({}, sent)
    assert.are.equal("off", bcfg.defaults.images)
    assert.truthy(messages[1]:find("applies on next", 1, true))
  end)

  it("is a route of :MDView", function()
    require("mdview.bindings.usrcmds").attach()
    vim.cmd("MDView images collapsed")
    require("lib.nvim.bindings.usercmd").delete("MDView")
    assert.same({ "collapsed" }, sent)
  end)
end)
