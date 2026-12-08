---@module 'tests.nvim.push_after_stop_spec'
-- A push that is still out when the session stops finds the relay gone and says
-- nothing about it.

---@diagnostic disable: undefined-global, duplicate-set-field

local relay_http = require("mdview.adapter.relay_http")
local ws = require("mdview.adapter.ws_client")

describe("pushes across :MDView stop", function()
  local saved, answers, said

  before_each(function()
    saved = { relay_http.post_async, vim.notify, vim.api.nvim_echo }
    answers, said = {}, {}
    relay_http.post_async = function(_, _, _, cb)
      answers[#answers + 1] = cb
    end
    vim.notify = function(msg)
      said[#said + 1] = msg
    end
    vim.api.nvim_echo = function(chunks)
      said[#said + 1] = chunks[1][1]
    end
    ws.reset_lanes()
  end)
  after_each(function()
    ws.reset_lanes()
    relay_http.post_async, vim.notify, vim.api.nvim_echo = unpack(saved)
  end)

  local function settle()
    vim.wait(100, function()
      return false
    end, 5)
  end

  local function fail_all()
    for _, cb in ipairs(answers) do
      cb(7, nil, { "could not connect" })
    end
    settle()
  end

  it("a failure is reported while the session runs", function()
    ws.send_markdown("/doc.md", "text", { immediate = true })
    assert.are.equal(1, #answers)
    fail_all()
    assert.is_truthy(table.concat(said, " "):find("could not connect", 1, true), vim.inspect(said))
  end)

  it("and not once the session was stopped, nor retried", function()
    ws.send_markdown("/doc.md", "text", { immediate = true })
    ws.send_markdown("/other.md", "text")
    assert.are.equal(2, #answers)
    ws.reset_lanes()
    fail_all()
    assert.are.same({}, said)
    assert.are.equal(2, #answers)
    assert.is_nil(next(ws._pending))
  end)

  it("stop ends the session's pushes before /close waits", function()
    local state = require("mdview.core.state")
    local send_close = ws.send_close
    local before, at_close = ws._epoch, nil
    ws.send_close = function()
      at_close = ws._epoch
    end
    state.set_server({})
    local ok, err = pcall(require("mdview.bindings.usrcmds.stop").stop, false)
    ws.send_close = send_close
    state.set_server(nil)
    assert.is_true(ok, tostring(err))
    assert.is_true(at_close ~= nil and at_close > before, "pushes still counted as live during /close")
  end)
end)
