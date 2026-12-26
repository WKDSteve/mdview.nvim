---@module 'tests.nvim.inbound_events_spec'
-- The inbound poll asks once per tick (GET /events) and applies each part of the
-- answer; a broken part does not stop the others, and a relay without the route
-- is asked queue by queue.

---@diagnostic disable: undefined-global, duplicate-set-field

-- The requests go through the stubbed jobstart here (see the helper).
dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers/post_over_jobstart.lua")()

local normalize = require("mdview.helper.normalize")
local inbound = require("mdview.adapter.inbound_poll")
local live = require("mdview.bindings.autocmds.live_push")
local ws = require("mdview.adapter.ws_client")
local state = require("mdview.core.state")

local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(buf, "mdview_spec_events.md")
vim.bo[buf].filetype = "markdown"
vim.api.nvim_set_current_buf(buf)
local KEY = assert(normalize.path(vim.api.nvim_buf_get_name(buf)))

local function line(n)
  return vim.api.nvim_buf_get_lines(buf, n - 1, n, false)[1]
end

local orig = {}
local calls = {}
---@type string
local answer = ""

local function drain()
  vim.wait(200, function()
    return false
  end, 10)
end

describe("inbound_poll over /events", function()
  before_each(function()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "- [ ] alpha", '<input name="who" value="old">' })
    live._last_doc[KEY] = KEY
    orig = {
      content = ws.send_content,
      doc = ws.send_doc,
      control = ws.send_control,
      jobstart = vim.fn.jobstart,
      server = state.get_server(),
      port = vim.g.mdview_server_port,
    }
    ws.send_content = function() end
    ws.send_doc = function() end
    ws.send_control = function() end
    calls = {}
    vim.fn.jobstart = function(argv, opts)
      calls[#calls + 1] = argv[#argv]
      opts.on_stdout(1, { answer })
      opts.on_exit(1, 0)
      return 1
    end
    state.set_server({ spec = true })
    vim.g.mdview_server_port = 43561
  end)

  after_each(function()
    inbound.stop()
    live._last_doc[KEY] = nil
    ws.send_content, ws.send_doc, ws.send_control = orig.content, orig.doc, orig.control
    vim.fn.jobstart = orig.jobstart
    state.set_server(orig.server)
    vim.g.mdview_server_port = orig.port
  end)

  it("starts one request per tick and applies both queues of the answer", function()
    answer = vim.json.encode({
      toggle = { { key = KEY, line = 1, checked = true } },
      field = { { key = KEY, name = "who", value = "new" } },
      nav = vim.NIL,
    })
    inbound._tick()
    drain()
    assert.are.equal(1, #calls)
    assert.is_truthy(calls[1]:find("/events?token=", 1, true))
    assert.are.equal("- [x] alpha", line(1))
    assert.are.equal('<input name="who" value="new">', line(2))
  end)

  it("applies the other queues when one part is broken", function()
    inbound._dispatch({ toggle = "garbage", field = { 7, { key = KEY, name = "who", value = "still" } } })
    drain()
    assert.are.equal('<input name="who" value="still">', line(2))
    assert.are.equal("- [ ] alpha", line(1))
  end)

  it("asks queue by queue once the relay has no /events", function()
    answer = "404 page not found"
    inbound._tick()
    answer = "null"
    calls = {}
    inbound._tick()
    assert.is_true(#calls >= 2, vim.inspect(calls))
    for _, url in ipairs(calls) do
      assert.is_nil(url:find("/events", 1, true))
    end
    assert.is_truthy(table.concat(calls, " "):find("/toggle?", 1, true))
  end)

  it("tries /events again with a new relay", function()
    answer = "404 page not found"
    inbound._tick()
    vim.g.mdview_server_port = 43562
    answer = "null"
    calls = {}
    inbound._tick()
    assert.are.equal(1, #calls)
    assert.is_truthy(calls[1]:find("/events", 1, true))
  end)
end)

describe("inbound_poll with no preview tab", function()
  local http = require("mdview.adapter.relay_http")
  local before = {}
  local asked = 0
  ---@type string
  local body = ""

  before_each(function()
    before = { get = http.get_async, server = state.get_server(), port = vim.g.mdview_server_port }
    asked = 0
    http.get_async = function(_, _, cb)
      asked = asked + 1
      cb(200, { body })
    end
    state.set_server({ spec = true })
    vim.g.mdview_server_port = 43562
  end)

  after_each(function()
    inbound.stop()
    http.get_async = before.get
    state.set_server(before.server)
    vim.g.mdview_server_port = before.port
  end)

  local function three_ticks()
    for _ = 1, 3 do
      inbound._tick()
      drain()
    end
  end

  it("asks once a second while the relay reports no tab, and every tick again after stop", function()
    body = '{"tabs":0}'
    three_ticks()
    assert.are.equal(1, asked)
    vim.wait(1100, function()
      return false
    end, 50)
    inbound._tick()
    assert.are.equal(2, asked)
    inbound.stop()
    inbound._tick()
    assert.are.equal(3, asked)
  end)

  it("asks every tick with a tab, and with a relay that does not say", function()
    body = '{"tabs":1}'
    three_ticks()
    assert.are.equal(3, asked)
    body = "{}"
    three_ticks()
    assert.are.equal(6, asked)
  end)
end)
