---@module 'tests.nvim.control_await_tab_spec'
-- A control sent while a freshly opened tab is not connected yet reaches it once
-- it is: the relay keeps no controls.

---@diagnostic disable: undefined-global, duplicate-set-field

local control = require("mdview.adapter.control")
local ws = require("mdview.adapter.ws_client")
local state = require("mdview.core.state")

describe("control and a tab that is still connecting", function()
  local saved, sent, rooms, asked

  before_each(function()
    saved = { ws.send_control, ws.tab_rooms, state.get_server, control.AWAIT_POLL_MS, control.AWAIT_LIMIT_MS }
    sent, rooms, asked = {}, {}, 0
    ws.send_control = function(room, json)
      sent[#sent + 1] = room .. " " .. json
    end
    ws.tab_rooms = function(cb)
      asked = asked + 1
      cb(rooms)
    end
    state.get_server = function()
      return {}
    end
    control.AWAIT_POLL_MS = 5
    control.reset()
  end)
  after_each(function()
    control.reset()
    ws.send_control, ws.tab_rooms, state.get_server, control.AWAIT_POLL_MS, control.AWAIT_LIMIT_MS = unpack(saved)
  end)

  local function wait(ms, done)
    vim.wait(ms, done or function()
      return false
    end, 2)
  end

  local function decoded(i)
    return vim.json.decode(sent[i]:match("^%S+ (.*)$"))
  end

  it("sends the commands again, in order, once the relay reports the tab", function()
    control.await_tab("/a.md")
    control.send({ editBlocks = true }, "/a.md")
    control.send({ zoom = 1.5 }, "/a.md")
    assert.are.equal(2, #sent)
    wait(40)
    assert.are.equal(2, #sent, "nothing again while the tab is not there")
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent == 4
    end)
    wait(40)
    assert.are.same({ sent[1], sent[2] }, { sent[3], sent[4] })
    assert.are.equal(4, #sent)
  end)

  -- The source-view-page sheet: "toggle" means something only after what came before it.
  it("keeps a command that goes with the ones before it", function()
    control.await_tab("/a.md")
    control.send({ sourceView = true }, "/a.md")
    control.send({ sourceView = "toggle" }, "/a.md")
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent == 4
    end)
    wait(40)
    assert.are.same({ sent[1], sent[2] }, { sent[3], sent[4] })
  end)

  -- The bars-page sheet: the tab was connected before the relay was asked and
  -- had the newest list already; the lists from before must not come after it.
  it("sends a bar list again only in the last control that has it", function()
    control.await_tab("/a.md")
    control.send({ buffers = false, groups = { { id = 1 } } }, "/a.md")
    control.send({ buffers = { { id = 3, modified = false } } }, "/a.md")
    control.send({ notice = "a.md closed" }, "/a.md")
    control.send({ buffers = { { id = 3, modified = true } } }, "/a.md")
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent == 7
    end)
    wait(40)
    assert.are.equal(7, #sent)
    assert.are.same({ groups = { { id = 1 } } }, decoded(5))
    assert.are.same({ notice = "a.md closed" }, decoded(6))
    assert.are.same({ buffers = { { id = 3, modified = true } } }, decoded(7))
  end)

  it("keeps an empty list of the callers' table when it leaves an older bar list out", function()
    control.await_tab("/a.md")
    local fields = { buffers = { { id = 1 } }, selection = { lines = {} } }
    control.send(fields, "/a.md")
    control.send({ buffers = { { id = 2 } } }, "/a.md")
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent == 4
    end)
    wait(40)
    assert.are.equal("/a.md " .. vim.json.encode({ selection = fields.selection }), sent[3])
  end)

  it("asks the relay only when something was sent, and only for an opened tab", function()
    control.await_tab("/a.md")
    control.send({ zoom = 2 }, "/b.md")
    wait(40)
    assert.are.equal(0, asked)
    assert.are.equal(1, #sent)
  end)

  it("gives up after the limit", function()
    control.AWAIT_LIMIT_MS = 20
    control.await_tab("/a.md")
    control.send({ zoom = 2 }, "/a.md")
    wait(80)
    local so_far = asked
    wait(40)
    assert.are.equal(so_far, asked)
    assert.are.equal(1, #sent)
  end)
end)
