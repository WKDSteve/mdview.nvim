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
    saved = {
      ws.send_control,
      ws.tab_rooms,
      state.get_server,
      control.AWAIT_POLL_MS,
      control.AWAIT_LIMIT_MS,
      control.MAX_CONTROL_BYTES,
    }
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
    ws.send_control, ws.tab_rooms, state.get_server, control.AWAIT_POLL_MS, control.AWAIT_LIMIT_MS, control.MAX_CONTROL_BYTES =
      unpack(saved)
  end)

  local function wait(ms, done)
    vim.wait(ms, done or function()
      return false
    end, 2)
  end

  local function decoded(i)
    return vim.json.decode(sent[i]:match("^%S+ (.*)$"))
  end

  it("sends the commands again, as one, once the relay reports the tab", function()
    control.await_tab("/a.md")
    control.send({ editBlocks = true }, "/a.md")
    control.send({ zoom = 1.5 }, "/a.md")
    assert.are.equal(2, #sent)
    wait(40)
    assert.are.equal(2, #sent, "nothing again while the tab is not there")
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent == 3
    end)
    wait(40)
    assert.are.equal(3, #sent)
    assert.are.same({ editBlocks = true, zoom = 1.5 }, decoded(3))
  end)

  -- The bars-page sheet: the tab was connected before the relay was asked and
  -- had the newest list already; the lists from before must not come after it.
  it("sends the last value of each field again, never an older one after it", function()
    control.await_tab("/a.md")
    control.send({ buffers = false, groups = { { id = 1 } } }, "/a.md")
    control.send({ buffers = { { id = 3, modified = false } } }, "/a.md")
    control.send({ notice = "a.md closed" }, "/a.md")
    control.send({ buffers = { { id = 3, modified = true } } }, "/a.md")
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent == 5
    end)
    wait(40)
    assert.are.equal(5, #sent)
    assert.are.same({
      buffers = { { id = 3, modified = true } },
      groups = { { id = 1 } },
      notice = "a.md closed",
    }, decoded(5))
  end)

  it("sends the callers' own tables again, not decoded JSON", function()
    control.await_tab("/a.md")
    control.send({ buffers = {} }, "/a.md")
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent == 2
    end)
    assert.are.equal(sent[1], sent[2])
  end)

  it("sends one control per field when together they are over the relay's limit", function()
    control.MAX_CONTROL_BYTES = 64
    control.await_tab("/a.md")
    control.send({ files = { list = { string.rep("f", 40) } } }, "/a.md")
    control.send({ buffers = { { id = 1, name = string.rep("b", 40) } } }, "/a.md")
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent == 4
    end)
    wait(40)
    assert.are.equal(4, #sent)
    local replayed = { decoded(3), decoded(4) }
    table.sort(replayed, function(x, y)
      return next(x) < next(y)
    end)
    assert.are.same({
      { buffers = { { id = 1, name = string.rep("b", 40) } } },
      { files = { list = { string.rep("f", 40) } } },
    }, replayed)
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
