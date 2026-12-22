---@module 'tests.nvim.closed_document_spec'
-- A document that is closed in Neovim leaves the preview (core/closed_document):
-- its room says that no document is open, nothing can be written back to it, and
-- opening it again shows it. Another previewable buffer in its place is shown as
-- before. The relay is faked (every send is recorded).

---@diagnostic disable: undefined-global, duplicate-set-field

local api = vim.api
local normalize = require("mdview.helper.normalize")
local autocmd = require("lib.nvim.bindings.autocmd")
local hub = require("mdview.bindings.autocmds.enter_hub")
local buffer_switch = require("mdview.bindings.autocmds.buffer_switch")
local live = require("mdview.bindings.autocmds.live_push")
local closed = require("mdview.core.closed_document")
local inbound = require("mdview.adapter.inbound_poll")
local side = require("mdview.core.side_tabs")
local pin = require("mdview.core.pin")
local ws = require("mdview.adapter.ws_client")
local state = require("mdview.core.state")
local browser = require("mdview.adapter.browser")
local bcfg = require("mdview.config.browser")

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
-- macOS: tempname() is below a symlink, and buffer names are resolved.
dir = (vim.uv or vim.loop).fs_realpath(dir) or dir
vim.fn.writefile({ "# A", "- [ ] todo" }, dir .. "/a.md")
vim.fn.writefile({ "# B" }, dir .. "/b.md")
vim.fn.writefile({ "a picture" }, dir .. "/p.png")
vim.fn.writefile({ "return 1" }, dir .. "/code.lua")

local A = assert(normalize.path(dir .. "/a.md"))
local B = assert(normalize.path(dir .. "/b.md"))
local P = assert(normalize.path(dir .. "/p.png"))
local ROOM = "the/room.md"

local KEEP = { "send_content", "send_doc", "send_control", "send_scroll", "send_spans", "wait_ready", "tab_rooms" }
local saved, sent, docs, waiting
local home, home_win, before

--- What the page of `room` shows: the last text it got.
local function shown(room)
  for i = #sent, 1, -1 do
    if sent[i].room == room then
      return sent[i].text
    end
  end
end

local function edit(path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  return api.nvim_get_current_buf()
end

--- Let the sweep that a deletion scheduled run.
local function settle()
  local done = false
  vim.schedule(function()
    done = true
  end)
  vim.wait(1000, function()
    return done
  end, 5)
end

local function count(room)
  local n = 0
  for _, s in ipairs(sent) do
    n = n + (s.room == room and 1 or 0)
  end
  return n
end

describe("a document closed in Neovim", function()
  before_each(function()
    saved = {
      get_server = state.get_server,
      key = state.get_preview_key(),
      behavior = bcfg.defaults.behavior,
      open = browser.open,
      notify = vim.notify,
      hidden = vim.o.hidden,
    }
    for _, name in ipairs(KEEP) do
      saved[name] = ws[name]
    end
    sent, docs, waiting = {}, {}, nil
    ws.send_content = function(room, lines, opts)
      sent[#sent + 1] = { room = room, text = table.concat(lines, "\n"), full = opts and opts.full }
    end
    ws.send_doc = function(room, path)
      docs[#docs + 1] = { room = room, path = path }
    end
    ws.send_control = function() end
    ws.send_scroll = function() end
    ws.send_spans = function() end
    ws.tab_rooms = function(cb)
      cb({})
    end
    ws.wait_ready = function(cb)
      if waiting then
        waiting[#waiting + 1] = cb
      else
        cb(true)
      end
    end
    browser.open = function()
      return { open_mode = "default" }, nil
    end
    vim.notify = function() end
    state.get_server = function()
      return {}
    end
    state.set_preview_key(ROOM)
    bcfg.defaults.behavior = "reuse"
    vim.o.hidden = true
    home, home_win = api.nvim_get_current_buf(), api.nvim_get_current_win()
    before = {}
    for _, buf in ipairs(api.nvim_list_bufs()) do
      before[buf] = true
    end
    -- An empty one of its own, for `:edit` to take over.
    api.nvim_set_current_buf(api.nvim_create_buf(true, false))
    local group = autocmd.group("mdview_closed_spec", true)
    hub.reset()
    pin.clear()
    buffer_switch.attach()
    live.attach(group)
    closed.attach(group)
  end)

  after_each(function()
    hub.reset()
    autocmd.group("mdview_closed_spec", true)
    pcall(api.nvim_del_augroup_by_name, "mdview_closed_spec")
    settle()
    api.nvim_set_current_win(home_win)
    vim.cmd("silent! only")
    api.nvim_set_current_buf(home)
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if not before[buf] then
        api.nvim_buf_delete(buf, { force = true })
      end
    end
    pin.clear()
    side.reset()
    live._cancel_pending()
    live._last_doc = {}
    closed.reset()
    for _, name in ipairs(KEEP) do
      ws[name] = saved[name]
    end
    browser.open, vim.notify, state.get_server = saved.open, saved.notify, saved.get_server
    state.set_preview_key(saved.key)
    bcfg.defaults.behavior = saved.behavior
    vim.o.hidden = saved.hidden
  end)

  for _, how in ipairs({ "bdelete", "bwipeout" }) do
    it("leaves the page with :" .. how .. ", which says that no document is open", function()
      local a = edit(A)
      assert.are.equal("# A\n- [ ] todo", shown(ROOM))
      vim.cmd[how](a)
      settle()
      assert.are.equal(closed.TEXT, shown(ROOM))
      assert.is_true(sent[#sent].full)
      assert.is_nil(live.shown_document(ROOM))
    end)
  end

  it("gives way to the previewable buffer that takes its place", function()
    edit(B)
    local a = edit(A)
    vim.cmd.bdelete(a)
    settle()
    assert.are.equal("# B", shown(ROOM))
    assert.are.equal(B, live.shown_document(ROOM))
    for _, s in ipairs(sent) do
      assert.are_not.equal(closed.TEXT, s.text)
    end
  end)

  it("gives way to a document another window shows when the focus is elsewhere", function()
    edit(B)
    vim.cmd("belowright split")
    local a = edit(A)
    vim.cmd("belowright split")
    vim.cmd.enew()
    vim.bo.buftype = "nofile"
    vim.cmd("bdelete " .. a)
    settle()
    assert.are.equal("# B", shown(ROOM))
  end)

  it("does not show a hidden document nobody looks at", function()
    vim.fn.bufload(vim.fn.bufadd(B))
    vim.cmd.split()
    local a = edit(A)
    api.nvim_set_current_win(home_win)
    vim.bo.buftype = "nofile"
    vim.cmd("bwipeout " .. a)
    settle()
    assert.are.equal(closed.TEXT, shown(ROOM))
  end)

  it("is shown again when it is opened again", function()
    vim.cmd.bdelete(edit(A))
    settle()
    edit(A)
    assert.are.equal("# A\n- [ ] todo", shown(ROOM))
    assert.are.equal(A, live.shown_document(ROOM))
    assert.is_nil(closed.closed_in(ROOM))
  end)

  it("is shown again when it is opened before the sweep ran", function()
    vim.cmd("bdelete! " .. edit(A))
    local pushes = count(ROOM)
    edit(A)
    settle()
    assert.are.equal("# A\n- [ ] todo", shown(ROOM))
    assert.are.equal(pushes + 1, count(ROOM))
  end)

  it("stays on the page while it is open and the focus goes elsewhere", function()
    edit(A)
    local n = #sent
    vim.cmd.split()
    vim.cmd.enew()
    vim.bo.buftype = "nofile"
    local other = edit(dir .. "/code.lua")
    vim.cmd.bwipeout(other)
    settle()
    assert.are.equal(n, #sent)
    assert.are.equal(A, live.shown_document(ROOM))
  end)

  it("stays on the page when it is reloaded or unloaded but still listed", function()
    local a = edit(A)
    vim.cmd("edit!")
    settle()
    assert.are.equal("# A\n- [ ] todo", shown(ROOM))
    local other = edit(dir .. "/code.lua")
    vim.cmd("bunload " .. a)
    vim.cmd("bwipeout " .. other) -- a deletion makes it look
    settle()
    assert.are.equal("# A\n- [ ] todo", shown(ROOM))
  end)

  it("takes no write-back", function()
    local a = edit(A)
    vim.cmd.bdelete(a)
    settle()
    inbound._handle_toggle(ROOM, 2, true, A)
    settle()
    assert.is_false(api.nvim_buf_is_loaded(a))
    assert.are.same({ "# A", "- [ ] todo" }, vim.fn.readfile(A))
    assert.are.equal(closed.TEXT, shown(ROOM))
  end)

  it("does not come back with a push that was still waiting", function()
    local a = edit(A)
    waiting = {}
    live.push_buffer_changes(a)
    buffer_switch.resync(a)
    local late = waiting
    waiting = nil
    vim.cmd.bdelete(a)
    settle()
    for _, cb in ipairs(late) do
      cb(true)
    end
    live.push_buffer_changes(a, { full = true })
    assert.are.equal(closed.TEXT, shown(ROOM))
  end)

  it("does not come back with a translation that was still running", function()
    local lang_rooms = require("mdview.core.lang_rooms")
    local mirror = require("mdview.core.mirror")
    local lines_async = mirror.lines_async
    local a = edit(A)
    assert(lang_rooms.add("es"))
    local late = {}
    mirror.lines_async = function(_, cb)
      late[#late + 1] = cb
    end
    live.push_buffer_changes(a, { full = true })
    buffer_switch.resync(a)
    mirror.lines_async = lines_async
    vim.cmd.bdelete(a)
    settle()
    local n = #sent
    for _, cb in ipairs(late) do
      cb({ "translated" }, true)
    end
    lang_rooms.reset()
    assert.is_true(#late >= 3)
    assert.are.equal(n, #sent)
  end)

  it("releases a pin on it, and the page follows again", function()
    local a = edit(A)
    pin.set(a)
    edit(B)
    assert.are.equal("# A\n- [ ] todo", shown(ROOM))
    vim.cmd("bdelete " .. a)
    settle()
    assert.is_false(pin.is_pinned())
    assert.are.equal("# B", shown(ROOM))
  end)

  it("releases a pin when the last push of the document in front was before the pin", function()
    local b = edit(B)
    local a = edit(A)
    pin.set(a)
    buffer_switch._last = B
    api.nvim_set_current_buf(b)
    vim.cmd("bdelete " .. a)
    settle()
    assert.are.equal("# B", shown(ROOM))
  end)

  it("keeps a pin on a document that is still open", function()
    local a = edit(A)
    pin.set(a)
    vim.cmd.bdelete(edit(B))
    settle()
    assert.are.equal(A, pin.get())
    assert.are.equal("# A\n- [ ] todo", shown(ROOM))
  end)

  it("leaves the tab of another display language too", function()
    local a = edit(A)
    live.announce_document(ROOM .. "#es", A)
    vim.cmd.bdelete(a)
    settle()
    assert.are.equal(closed.TEXT, shown(ROOM .. "#es"))
  end)

  it("stays in a tab of its own that a link opened", function()
    local b = assert(side.load(B)) -- listed, as the link leaves it
    side._rooms["tab:" .. B] = B
    live.announce_document("tab:" .. B, B)
    vim.cmd("bdelete " .. b)
    settle()
    assert.is_nil(shown("tab:" .. B))
    assert.are.equal(B, live.shown_document("tab:" .. B))
  end)

  it("leaves its own tab with a tab per document, and comes back into it", function()
    bcfg.defaults.behavior = "new_tab"
    local a = edit(A)
    live.push_buffer_changes(a, { full = true })
    vim.cmd.bdelete(a)
    settle()
    assert.are.equal(closed.TEXT, shown(A))
    edit(A)
    assert.are.equal("# A\n- [ ] todo", shown(A))
    assert.is_nil(closed.closed_in(A))
  end)

  it("is a picture: the page is told a name that is not one", function()
    local p = edit(P)
    assert.are.equal(P, docs[#docs].path)
    vim.cmd.bdelete(p)
    settle()
    assert.are.equal(closed.TEXT, shown(ROOM))
    assert.are.equal(vim.fs.dirname(P) .. "/" .. closed.NAME, docs[#docs].path)
    live.push_buffer_changes(p) -- an edit that waited for the throttle
    assert.are.equal(closed.TEXT, shown(ROOM))
    edit(P)
    assert.are.equal(P, docs[#docs].path)
  end)

  it("is put right by Sync when the page missed it", function()
    vim.cmd.bdelete(edit(A))
    settle()
    local n = count(ROOM)
    closed.sweep()
    assert.are.equal(n, count(ROOM))
    require("mdview.bindings.autocmds.auto_reload").sync_all()
    assert.are.equal(n + 1, count(ROOM))
    assert.are.equal(closed.TEXT, shown(ROOM))
  end)

  it("is put right by Sync when nobody noticed the closing", function()
    local a = edit(A)
    vim.cmd("noautocmd bdelete " .. a)
    settle()
    assert.are.equal("# A\n- [ ] todo", shown(ROOM))
    require("mdview.bindings.autocmds.auto_reload").sync_all()
    assert.are.equal(closed.TEXT, shown(ROOM))
  end)
end)
