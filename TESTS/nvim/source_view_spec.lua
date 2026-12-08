---@module 'tests.nvim.source_view_spec'
-- :MDView source [on|off|toggle]: the control update it pushes to the preview
-- tab. What the tab does with it is TESTS/client/viewSwitch.dom.test.ts.
-- control.send is stubbed at its one real definition, as in
-- usrcmds_write_spec.lua.

---@diagnostic disable: undefined-global, duplicate-set-field

local control = require("mdview.adapter.control")
local state = require("mdview.core.state")
local source = require("mdview.bindings.usrcmds.source")

local orig = { notify = vim.notify, send = control.send }

-- Whether this machine has a local client build must not change what is said here
-- (features_spec.lua tests that warning).
local features = require("mdview.core.features")
local real_check = features.check

describe(":MDView source", function()
  local sent, messages, delivered

  before_each(function()
    features.check = function()
      return true
    end
    sent, messages, delivered = {}, {}, true
    vim.notify = function(msg)
      messages[#messages + 1] = msg
    end
    control.send = function(fields)
      sent[#sent + 1] = fields
      return delivered
    end
    state.set_server({ pid = 1 })
  end)

  after_each(function()
    features.check = real_check
    state.set_server(nil)
    vim.notify = orig.notify
    control.send = orig.send
  end)

  it("sends on, off and toggle (also without an argument)", function()
    source.run("on")
    source.run("OFF")
    source.run("toggle")
    source.run(nil)
    assert.same({
      { sourceView = true },
      { sourceView = false },
      { sourceView = "toggle" },
      { sourceView = "toggle" },
    }, sent)
    assert.same({}, messages)
  end)

  it("sends nothing for an unknown word", function()
    source.run("raw")
    assert.same({}, sent)
    assert.truthy(messages[1]:find("on, off, toggle", 1, true))
  end)

  it("says so without a session and when the tab is out of reach", function()
    state.set_server(nil)
    source.run("on")
    assert.same({}, sent)
    assert.truthy(messages[1]:find("no preview session", 1, true))
    state.set_server({ pid = 1 })
    delivered = false
    source.run("on")
    assert.truthy(messages[2]:find("could not reach", 1, true))
  end)

  it("is a route of :MDView", function()
    require("mdview.bindings.usrcmds").attach()
    vim.cmd("MDView source on")
    require("lib.nvim.bindings.usercmd").delete("MDView")
    assert.same({ { sourceView = true } }, sent)
  end)
end)
