---@module 'tests.nvim.side_tabs_spec'
-- A link clicked with the "new tab" intent gets a room and a tab of its own: the
-- editor keeps its buffer, an open tab is not duplicated, edits of that document
-- reach it and its write-backs go to its own buffer without taking over the
-- main tab.

---@diagnostic disable: undefined-global, duplicate-set-field

local normalize = require("mdview.helper.normalize")
local inbound = require("mdview.adapter.inbound_poll")
local live = require("mdview.bindings.autocmds.live_push")
local side = require("mdview.core.side_tabs")
local ws = require("mdview.adapter.ws_client")
local state = require("mdview.core.state")
local browser = require("mdview.adapter.browser")
local bcfg = require("mdview.config.browser")

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
-- macOS: tempname() is below a symlink, and buffer names are resolved.
dir = (vim.uv or vim.loop).fs_realpath(dir) or dir
vim.fn.writefile({ "# Main", "[other](other.md)" }, dir .. "/main.md")
vim.fn.writefile({ "# Other", "- [ ] todo", "[third](third.md)" }, dir .. "/other.md")
vim.fn.writefile({ "# Third" }, dir .. "/third.md")

local MAIN = assert(normalize.path(dir .. "/main.md"))
local OTHER = assert(normalize.path(dir .. "/other.md"))
local THIRD = assert(normalize.path(dir .. "/third.md"))
local ROOM = "tab:" .. OTHER

local orig = {}
local sent, opened, controls, tabs

local function pushed_to(room)
  local list = {}
  for _, s in ipairs(sent) do
    if s.room == room then
      list[#list + 1] = s.text
    end
  end
  return list
end

local function buf_of(path)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if normalize.path(vim.api.nvim_buf_get_name(b)) == path then
      return b
    end
  end
end

local main_buf = vim.fn.bufadd(MAIN)
vim.fn.bufload(main_buf)
vim.api.nvim_set_current_buf(main_buf)

describe("a preview tab of its own for a link", function()
  before_each(function()
    orig = {
      content = ws.send_content,
      doc = ws.send_doc,
      control = ws.send_control,
      tabs = ws.tab_rooms,
      status = ws.tab_status,
      seqs_now = ws.tab_seqs_now,
      open = browser.open,
      server = state.get_server(),
      key = state.get_preview_key(),
      behavior = bcfg.defaults.behavior,
      display = bcfg.defaults.require_display,
      token = state.get_token(),
    }
    sent, opened, controls, tabs = {}, {}, {}, {}
    ws.send_content = function(room, lines)
      sent[#sent + 1] = { room = room, text = table.concat(lines, "\n") }
    end
    ws.send_doc = function() end
    ws.send_control = function(room, json)
      controls[#controls + 1] = { room = room, json = json }
    end
    ws.tab_rooms = function(cb)
      cb(tabs)
    end
    -- adapter/control asks it for a tab that opens; a relay that does not say the tabs' numbers.
    ws.tab_status = function(cb)
      cb(tabs, nil)
    end
    ws.tab_seqs_now = function()
      return nil, true
    end
    browser.open = function(url)
      opened[#opened + 1] = url
      return true
    end
    state.set_server({ spec = true })
    state.set_preview_key(MAIN)
    state.set_token("spec-token")
    bcfg.defaults.behavior = "reuse"
    bcfg.defaults.require_display = false
    side.reset()
    live._last_doc = { [MAIN] = MAIN }
  end)

  after_each(function()
    ws.send_content, ws.send_doc, ws.send_control, ws.tab_rooms = orig.content, orig.doc, orig.control, orig.tabs
    ws.tab_status, ws.tab_seqs_now = orig.status, orig.seqs_now
    browser.open = orig.open
    state.set_server(orig.server)
    state.set_preview_key(orig.key)
    state.set_token(orig.token)
    bcfg.defaults.behavior, bcfg.defaults.require_display = orig.behavior, orig.display
    side.reset()
    live._last_doc = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      local name = normalize.path(vim.api.nvim_buf_get_name(b))
      if name == OTHER or name == THIRD then
        pcall(vim.api.nvim_buf_delete, b, { force = true })
      end
    end
  end)

  it("opens a room and a tab of its own and leaves the window alone", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    assert.are.equal(main_buf, vim.api.nvim_get_current_buf())
    assert.are.equal(1, #opened)
    assert.is_truthy(opened[1]:lower():find("key=tab%3a", 1, true), opened[1])
    assert.is_truthy(pushed_to(ROOM)[1]:find("# Other", 1, true))
    assert.are.same({}, pushed_to(MAIN))
    assert.are.equal(OTHER, live.shown_document(ROOM))
  end)

  it("keys the tab by the name of the buffer, however the path reached it", function()
    -- A path through a symlink: the buffer Neovim has for it carries the resolved name.
    local buf = vim.fn.bufadd(OTHER)
    vim.fn.bufload(buf)
    vim.bo[buf].filetype = "markdown"
    local load = side.load
    side.load = function()
      return buf
    end
    local ok, err = pcall(side.open, dir .. "/alias/other.md", MAIN)
    side.load = load
    assert(ok, err)
    assert.are.same({ ROOM }, side.rooms_for(OTHER))
  end)

  it("opens it as a tab that no later session takes over", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    assert.is_truthy(opened[1]:find("&reuse=0", 1, true), opened[1])
  end)

  it("forgets a tab that stayed gone, and keeps one that came back", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    side._opening = {}
    local every = side._prune_ms
    side._prune_ms = 0
    tabs = {}
    side.prune()
    tabs = { ROOM }
    side.prune()
    tabs = {}
    side.prune()
    local after_one_miss = side.is_side(ROOM)
    side.prune()
    side._prune_ms = every
    assert.is_true(after_one_miss)
    assert.is_false(side.is_side(ROOM))
  end)

  it("does not open a second tab for a document that has one", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    tabs = { MAIN, ROOM }
    inbound._handle_nav(MAIN, "other.md", "new")
    assert.are.equal(1, #opened)
    assert.are.equal(2, #pushed_to(ROOM))
    assert.is_truthy(controls[#controls].json:find("Already open", 1, true))
  end)

  it("does not open a second tab while the first one is still connecting", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    inbound._handle_nav(MAIN, "other.md", "new")
    assert.are.equal(1, #opened)
  end)

  it("writes a tick of that tab into its own buffer, not into the main tab", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    sent = {}
    inbound._handle_toggle(ROOM, 2, true)
    local buf = assert(buf_of(OTHER))
    assert.are.equal("- [x] todo", vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1])
    assert.is_truthy(pushed_to(ROOM)[1]:find("[x] todo", 1, true))
    assert.are.same({}, pushed_to(MAIN))
  end)

  it("loads a document again that was unloaded meanwhile", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    vim.api.nvim_buf_delete(assert(buf_of(OTHER)), { force = true, unload = true })
    inbound._handle_toggle(ROOM, 2, true)
    assert.are.equal("- [x] todo", vim.api.nvim_buf_get_lines(assert(buf_of(OTHER)), 1, 2, false)[1])
  end)

  it("follows edits of its document, also while the preview is pinned elsewhere", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    local pin = require("mdview.core.pin")
    local blocks = pin.blocks
    pin.blocks = function(b)
      return b ~= main_buf
    end
    sent = {}
    local ok, err = pcall(live.push_buffer_changes, assert(buf_of(OTHER)), { full = true })
    pin.blocks = blocks
    assert(ok, err)
    assert.are.equal(1, #pushed_to(ROOM))
    assert.are.same({}, pushed_to(MAIN))
  end)

  it("navigates a plain click inside it within that tab", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    inbound._handle_nav(ROOM, "third.md")
    assert.are.equal(main_buf, vim.api.nvim_get_current_buf())
    assert.are.equal(THIRD, live.shown_document(ROOM))
    assert.are.same({ ROOM }, side.rooms_for(THIRD))
  end)

  it("gets the editor-wide controls, not the ones about the cursor", function()
    inbound._handle_nav(MAIN, "other.md", "new")
    controls = {}
    local control = require("mdview.adapter.control")
    control.send({ editBlocks = true })
    control.send({ selection = false })
    local to_room = 0
    for _, c in ipairs(controls) do
      if c.room == ROOM then
        to_room = to_room + 1
        assert.is_truthy(c.json:find("editBlocks", 1, true))
      end
    end
    assert.are.equal(1, to_room)
  end)

  it("is no tab for a shared relay to take over", function()
    local shared = require("mdview.adapter.shared_relay")
    local saved = shared._tabs
    shared._tabs = { ROOM }
    state.set_preview_key(nil)
    local room = shared.tab_room()
    shared._tabs = saved
    assert.is_nil(room)
  end)
end)
