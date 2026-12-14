---@module 'tests.nvim.tab_bar_spec'
-- The bar of Neovim tabs in the preview: the list Neovim sends, and what a
-- click in the bar (over /nav, "mdview-tab:<handle>") does.

---@diagnostic disable: undefined-global, duplicate-set-field

local tab_bar = require("mdview.core.tab_bar")
local control = require("mdview.adapter.control")
local state = require("mdview.core.state")
local inbound = require("mdview.adapter.inbound_poll")
local bcfg = require("mdview.config.browser")

local ROOM = "room.md"

describe("the tab bar", function()
  local saved, sent, notes, home, bufs_before

  before_each(function()
    saved = {
      send = control.send,
      broadcast = control.broadcast,
      get_server = state.get_server,
      get_mode = vim.api.nvim_get_mode,
      tab_bar = bcfg.defaults.tab_bar,
      group_bar = bcfg.defaults.group_bar,
    }
    sent, notes = {}, {}
    control.send = function(fields, room)
      if fields.tabs ~= nil then
        sent[#sent + 1] = { room = room, tabs = fields.tabs }
      end
      if fields.notice then
        notes[#notes + 1] = fields.notice
      end
      return true
    end
    control.broadcast = function(fields)
      sent[#sent + 1] = { room = "*", tabs = fields.tabs }
      return true
    end
    state.get_server = function()
      return {}
    end
    bcfg.defaults.tab_bar = true
    -- The tab bar alone: the group bar (on by default) would keep it running.
    bcfg.defaults.group_bar = false
    home = vim.api.nvim_get_current_tabpage()
    bufs_before = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      bufs_before[b] = true
    end
  end)

  after_each(function()
    control.send, control.broadcast, state.get_server = saved.send, saved.broadcast, saved.get_server
    vim.api.nvim_get_mode = saved.get_mode
    bcfg.defaults.tab_bar = saved.tab_bar
    bcfg.defaults.group_bar = saved.group_bar
    vim.api.nvim_set_current_tabpage(home)
    vim.cmd("silent! tabonly!")
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not bufs_before[b] then
        vim.api.nvim_buf_delete(b, { force = true })
      end
    end
  end)

  --- A second tab with a Markdown buffer named `name`; returns its handle.
  local function open_md_tab(name)
    vim.cmd("tabnew")
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_name(buf, name)
    vim.bo[buf].filetype = "markdown"
    return vim.api.nvim_get_current_tabpage()
  end

  it("lists the tabs in order: number, file name, previewable, current", function()
    local first = vim.api.nvim_get_current_tabpage()
    local second = open_md_tab("mdview_spec_tabbar_second.md")
    local list = tab_bar.list()
    assert.are.equal(2, #list)
    assert.are.same({ first, 1, false }, { list[1].id, list[1].nr, list[1].current })
    assert.are.same(
      { second, 2, "mdview_spec_tabbar_second.md", true, true },
      { list[2].id, list[2].nr, list[2].name, list[2].md, list[2].current }
    )
  end)

  it("calls an unnamed buffer [No Name] and does not count it as previewable", function()
    vim.cmd("tabnew")
    local last = tab_bar.list()[2]
    assert.are.equal("[No Name]", last.name)
    assert.is_false(last.md)
  end)

  it("a click switches Neovim to that tab", function()
    local first = vim.api.nvim_get_current_tabpage()
    open_md_tab("mdview_spec_tabbar_click.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. first)
    assert.are.equal(first, vim.api.nvim_get_current_tabpage())
  end)

  it("arrives through /nav and is never taken for a file", function()
    local first = vim.api.nvim_get_current_tabpage()
    open_md_tab("mdview_spec_tabbar_nav.md")
    local warned = false
    local orig_notify = vim.notify
    vim.notify = function(msg)
      warned = warned or tostring(msg):find("not found", 1, true) ~= nil
    end
    local ok, err = pcall(inbound._handle_nav, ROOM, tab_bar.PREFIX .. first)
    vim.notify = orig_notify
    assert(ok, err)
    assert.are.equal(first, vim.api.nvim_get_current_tabpage())
    assert.is_false(warned)
  end)

  it("a tab that was just loaded gets the list for its room", function()
    tab_bar.handle(ROOM, tab_bar.PREFIX .. tab_bar.REFRESH)
    assert.are.equal(1, #sent)
    assert.are.equal(ROOM, sent[1].room)
    assert.are.equal(#vim.api.nvim_list_tabpages(), #sent[1].tabs)
  end)

  it("a tab closed since the list was sent: nothing switches, the list is sent again", function()
    local here = vim.api.nvim_get_current_tabpage()
    local gone = open_md_tab("mdview_spec_tabbar_gone.md")
    vim.cmd("tabclose")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. gone)
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "1.5")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "x")
    assert.are.equal(here, vim.api.nvim_get_current_tabpage())
    assert.are.equal(3, #sent)
  end)

  it("takes only a plain integer for a handle, without an error", function()
    local here = vim.api.nvim_get_current_tabpage()
    open_md_tab("mdview_spec_tabbar_odd.md")
    for _, odd in ipairs({ "1e400", "inf", "0x" .. here, " " .. here, here .. ".0", "-1", "99999999999999999999" }) do
      local ok, err = pcall(tab_bar.handle, ROOM, tab_bar.PREFIX .. odd)
      assert(ok, odd .. ": " .. tostring(err))
    end
    assert.are_not.equal(here, vim.api.nvim_get_current_tabpage())
  end)

  it("while Neovim is not in Normal mode it stays put and says so", function()
    local first = vim.api.nvim_get_current_tabpage()
    local second = open_md_tab("mdview_spec_tabbar_busy.md")
    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    tab_bar.handle(ROOM, tab_bar.PREFIX .. first)
    assert.are.equal(second, vim.api.nvim_get_current_tabpage())
    assert.are.equal(1, #notes)
    assert.are.equal(1, #sent) -- the bar is set back to the tab Neovim is in
    assert.is_true(sent[1].tabs[2].current)
  end)

  it("does nothing while switched off", function()
    local first = vim.api.nvim_get_current_tabpage()
    local second = open_md_tab("mdview_spec_tabbar_off.md")
    bcfg.defaults.tab_bar = false
    tab_bar.handle(ROOM, tab_bar.PREFIX .. first)
    tab_bar.handle(ROOM, tab_bar.PREFIX .. tab_bar.REFRESH)
    assert.is_false(tab_bar.push())
    assert.are.equal(second, vim.api.nvim_get_current_tabpage())
    assert.are.equal(0, #sent)
  end)

  it("knows its own hrefs and nothing else", function()
    assert.is_true(tab_bar.is_request("mdview-tab:3"))
    assert.is_false(tab_bar.is_request("docs/mdview-tab.md"))
    assert.is_false(tab_bar.is_request(nil))
  end)

  it("a burst of changes sends the list once", function()
    tab_bar.schedule()
    tab_bar.schedule()
    tab_bar.schedule()
    vim.wait(tab_bar.DEBOUNCE_MS * 10, function()
      return #sent > 0
    end, 5)
    vim.wait(tab_bar.DEBOUNCE_MS * 2)
    assert.are.equal(1, #sent)
    assert.are.equal("*", sent[1].room)
  end)

  it(":MDView tabbar off removes the bar from the previews", function()
    require("mdview.bindings.usrcmds.tabbar").run("off")
    assert.is_false(bcfg.defaults.tab_bar)
    assert.are.same({ { room = "*", tabs = false } }, sent)
  end)
end)
