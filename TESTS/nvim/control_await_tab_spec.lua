---@module 'tests.nvim.control_await_tab_spec'
-- A control sent while a freshly opened tab is not connected yet reaches it once
-- it is: the relay keeps no controls. The first part is a relay before v0.4.16,
-- which does not say which tabs got a control; the second one says it.

---@diagnostic disable: undefined-global, duplicate-set-field

local control = require("mdview.adapter.control")
local ws = require("mdview.adapter.ws_client")
local state = require("mdview.core.state")

describe("control and a tab that is still connecting (a relay that does not answer)", function()
  local saved, sent, rooms, asked

  before_each(function()
    saved = {
      ws.send_control,
      ws.tab_status,
      state.get_server,
      control.AWAIT_POLL_MS,
      control.AWAIT_LIMIT_MS,
      ws.tab_seqs_now,
    }
    sent, rooms, asked = {}, {}, 0
    ws.tab_seqs_now = function()
      return nil, true
    end
    ws.send_control = function(room, json, opts)
      sent[#sent + 1] = room .. " " .. json
      if opts and opts.on_answer then
        vim.schedule(function()
          opts.on_answer(nil)
        end)
      end
    end
    ws.tab_status = function(cb)
      asked = asked + 1
      cb(rooms, nil)
    end
    state.get_server = function()
      return {}
    end
    control.AWAIT_POLL_MS = 5
    control.reset()
  end)
  after_each(function()
    control.reset()
    ws.send_control, ws.tab_status, state.get_server, control.AWAIT_POLL_MS, control.AWAIT_LIMIT_MS, ws.tab_seqs_now =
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

  it("carries a file name that is not UTF-8 as valid UTF-8, at once and in the replay", function()
    local files = { { name = "caf\233.md" }, { name = "\195\164.md" } }
    control.await_tab("/a.md")
    control.send({ files = files, tabs = {} }, "/a.md")
    control.send({ tabs = {} }, "/a.md") -- the first is cut down to its files in the replay
    rooms = { "/a.md" }
    wait(1000, function()
      return #sent >= 4
    end)
    for _, i in ipairs({ 1, 3 }) do
      assert.is_true((pcall(vim.fn.json_encode, sent[i])), "not UTF-8: " .. sent[i])
      assert.are.same({ { name = "caf\195\169.md" }, { name = "\195\164.md" } }, decoded(i).files)
    end
    assert.is_nil(decoded(3).tabs)
  end)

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

  it("polls the relay only when something was sent, and only for an opened tab", function()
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

-- A relay from v0.4.16 on numbers the tabs as they join and answers which ones
-- got a control.
describe("control and a tab that is still connecting (a relay that answers)", function()
  local saved, tabs, seq, received, posts

  --- A tab joins room `room`; returns its number.
  local function join(room)
    seq = seq + 1
    tabs[#tabs + 1] = { room = room, seq = seq }
    received[seq] = {}
    return seq
  end

  before_each(function()
    saved = {
      ws.send_control,
      ws.tab_status,
      state.get_server,
      control.AWAIT_POLL_MS,
      control.AWAIT_LIMIT_MS,
      ws.tab_seqs_now,
    }
    tabs, seq, received, posts = {}, 0, {}, {}
    ws.send_control = function(room, json, opts)
      local after = opts and opts.after or 0
      posts[#posts + 1] = { room = room, json = json, after = opts and opts.after }
      local reached = {}
      for _, tab in ipairs(tabs) do
        if tab.room == room and tab.seq > after then
          table.insert(received[tab.seq], json)
          reached[#reached + 1] = tab.seq
        end
      end
      if opts and opts.on_answer then
        vim.schedule(function()
          opts.on_answer(reached)
        end)
      end
    end
    local function status()
      local rooms, seqs = {}, {}
      for _, tab in ipairs(tabs) do
        if not seqs[tab.room] then
          rooms[#rooms + 1] = tab.room
        end
        seqs[tab.room] = math.max(seqs[tab.room] or 0, tab.seq)
      end
      return rooms, seqs
    end
    ws.tab_status = function(cb)
      cb(status())
    end
    ws.tab_seqs_now = function()
      local _, seqs = status()
      return seqs, true
    end
    state.get_server = function()
      return {}
    end
    control.AWAIT_POLL_MS = 5
    control.reset()
  end)
  after_each(function()
    control.reset()
    ws.send_control, ws.tab_status, state.get_server, control.AWAIT_POLL_MS, control.AWAIT_LIMIT_MS, ws.tab_seqs_now =
      unpack(saved)
  end)

  local function wait(ms, done)
    vim.wait(ms, done or function()
      return false
    end, 2)
  end

  local function decoded(list)
    return vim.tbl_map(vim.json.decode, list)
  end

  it("sends again, in order, what reached no tab, once the tab is there", function()
    control.await_tab("/a.md")
    control.send({ sourceView = true }, "/a.md")
    control.send({ sourceView = "toggle" }, "/a.md")
    wait(40)
    assert.are.equal(2, #posts, "nothing again while the tab is not there")
    local tab = join("/a.md")
    wait(1000, function()
      return #received[tab] == 2
    end)
    wait(40)
    assert.are.same({ { sourceView = true }, { sourceView = "toggle" } }, decoded(received[tab]))
    assert.are.equal(0, posts[3].after)
  end)

  -- The source-view-page sheet: the tab joined before the controls were sent
  -- and got them live; sent again, "toggle" undid itself (or was lost in the
  -- reload of the page) and the page booted in the other view.
  it("does not send again what the new tab got live", function()
    control.await_tab("/a.md")
    local tab = join("/a.md")
    control.send({ sourceView = true }, "/a.md")
    control.send({ sourceView = "toggle" }, "/a.md")
    wait(80)
    assert.are.same({ { sourceView = true }, { sourceView = "toggle" } }, decoded(received[tab]))
    assert.are.equal(2, #posts)
  end)

  -- A second tab in the same room: the first one got everything live and must
  -- not get it twice; the new one gets what it missed.
  it("sends again only to the new tab when the room has an older one", function()
    local old = join("/a.md")
    control.await_tab("/a.md")
    control.send({ sourceView = "toggle" }, "/a.md")
    control.send({ zoom = 1.5 }, "/a.md")
    wait(40)
    assert.are.equal(2, #posts, "the old tab is no sign of the new one")
    local new = join("/a.md")
    control.send({ zoom = 2 }, "/a.md")
    wait(1000, function()
      return #received[new] == 3
    end)
    wait(40)
    assert.are.same({ { sourceView = "toggle" }, { zoom = 1.5 }, { zoom = 2 } }, decoded(received[old]))
    assert.are.same({ { zoom = 2 }, { sourceView = "toggle" }, { zoom = 1.5 } }, decoded(received[new]))
    assert.are.equal(old, posts[4].after)
  end)

  -- Asked without waiting, the answer may come after the tab joined: the new
  -- tab would be taken for an old one and get nothing again.
  it("reads the newest tab of the room before the tab is opened", function()
    local real = ws.tab_seqs_now
    ws.tab_seqs_now = function()
      local seqs, answered = real()
      join("/a.md")
      return seqs, answered
    end
    control.await_tab("/a.md")
    ws.tab_seqs_now = real
    local tab = seq
    tabs[1] = nil
    control.send({ sourceView = "toggle" }, "/a.md")
    tabs[1] = { room = "/a.md", seq = tab }
    wait(1000, function()
      return #received[tab] == 1
    end)
    assert.are.same({ { sourceView = "toggle" } }, decoded(received[tab]))
  end)

  it("does not wait for a POST that hangs longer than its lane", function()
    local real, stall = ws.send_control, ws.LANE_STALL_MS
    ws.LANE_STALL_MS = 30
    local hung = true
    ws.send_control = function(room, json, opts)
      if hung then
        hung = false
        posts[#posts + 1] = { room = room, json = json }
        return
      end
      real(room, json, opts)
    end
    control.await_tab("/a.md")
    control.send({ zoom = 3 }, "/a.md")
    local tab = join("/a.md")
    wait(1000, function()
      return #received[tab] == 1
    end)
    ws.send_control, ws.LANE_STALL_MS = real, stall
    assert.are.same({ { zoom = 3 } }, decoded(received[tab]))
  end)

  it("leaves out an older bar list the new tab has a newer one of", function()
    control.await_tab("/a.md")
    control.send({ buffers = { { id = 1 } }, notice = "a.md closed" }, "/a.md")
    local tab = join("/a.md")
    control.send({ buffers = { { id = 2 } } }, "/a.md")
    wait(1000, function()
      return #received[tab] == 2
    end)
    wait(40)
    assert.are.same({ { buffers = { { id = 2 } } }, { notice = "a.md closed" } }, decoded(received[tab]))
  end)

  it("does not send again a control a newer one replaced before it was sent", function()
    local real = ws.send_control
    ws.send_control = function(room, json, opts)
      if json:find("selection", 1, true) and opts and opts.on_drop and not json:find("2", 1, true) then
        posts[#posts + 1] = { room = room, json = json, dropped = true }
        vim.schedule(opts.on_drop)
        return
      end
      real(room, json, opts)
    end
    control.await_tab("/a.md")
    control.send({ selection = { lines = { 1 } } }, "/a.md")
    control.send({ selection = { lines = { 2 } } }, "/a.md")
    local tab = join("/a.md")
    wait(1000, function()
      return #received[tab] == 1
    end)
    wait(40)
    assert.are.same({ { selection = { lines = { 2 } } } }, decoded(received[tab]))
  end)
end)

describe("the relay's answers about tabs", function()
  it("reads which tabs got a control", function()
    assert.are.same({ 1, 4 }, ws.parse_control_answer({ '{"tabs":[1,"x",4]}' }))
    assert.are.same({}, ws.parse_control_answer({ '{"tabs":[]}' }))
    assert.is_nil(ws.parse_control_answer(nil), "a relay before v0.4.16: 204, no body")
    assert.is_nil(ws.parse_control_answer({ "payload too large" }))
  end)

  it("reads the newest tab of each room", function()
    local body = '{"protocol":1,"tabs":["/a.md"],"tabSeq":{"/a.md":3,"/b.md":"x"}}'
    assert.are.same({ ["/a.md"] = 3 }, ws.parse_tab_seqs(body))
    assert.are.same({}, ws.parse_tab_seqs('{"tabs":[],"tabSeq":{}}'))
    assert.is_nil(ws.parse_tab_seqs('{"protocol":1,"tabs":[]}'), "a relay before v0.4.16")
    assert.is_nil(ws.parse_tab_seqs(nil))
  end)

  it("posts after= and hands the answer on", function()
    local relay_http = require("mdview.adapter.relay_http")
    local real = relay_http.post_async
    local urls, answers = {}, {}
    relay_http.post_async = function(url, _, _, cb)
      urls[#urls + 1] = url
      vim.schedule(function()
        cb(#urls == 1 and 0 or 7, #urls == 1 and { '{"tabs":[2]}' } or nil, nil)
      end)
    end
    local ok, err = pcall(function()
      ws.send_control("/x.md", '{"zoom":1}', {
        after = 1,
        on_answer = function(tabs)
          answers[#answers + 1] = tabs
        end,
      })
      ws.send_control("/x.md", '{"zoom":2}', {
        on_answer = function(tabs)
          answers[#answers + 1] = tabs
        end,
      })
      vim.wait(1000, function()
        return #answers == 2
      end, 2)
    end)
    relay_http.post_async = real
    ws.reset_lanes()
    assert(ok, err)
    assert.is_truthy(urls[1]:find("&after=1", 1, true), urls[1])
    assert.is_falsy(urls[2]:find("after=", 1, true), urls[2])
    assert.are.same({ { 2 }, {} }, answers, "a failed POST reached no tab")
  end)
end)
