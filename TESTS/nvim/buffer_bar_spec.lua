---@module 'tests.nvim.buffer_bar_spec'
-- The buffer bar and the group bar in the preview (core/tab_bar): the lists
-- Neovim sends, and what a click there (over /nav) does.

---@diagnostic disable: undefined-global, duplicate-set-field

local tab_bar = require("mdview.core.tab_bar")
local control = require("mdview.adapter.control")
local state = require("mdview.core.state")
local bcfg = require("mdview.config.browser")

local ROOM = "room.md"

describe("the buffer and group bars", function()
  local saved, sent, notes, kinds, home, bufs_before

  before_each(function()
    saved = {
      send = control.send,
      broadcast = control.broadcast,
      get_server = state.get_server,
      get_mode = vim.api.nvim_get_mode,
      tab_bar = bcfg.defaults.tab_bar,
      buffer_bar = bcfg.defaults.buffer_bar,
      group_bar = bcfg.defaults.group_bar,
    }
    sent, notes, kinds = {}, {}, {}
    control.send = function(fields, room)
      if fields.notice then
        notes[#notes + 1] = fields.notice
        kinds[#kinds + 1] = fields.noticeKind
      else
        sent[#sent + 1] = vim.tbl_extend("force", { room = room }, fields)
      end
      return true
    end
    control.broadcast = function(fields)
      sent[#sent + 1] = vim.tbl_extend("force", { room = "*" }, fields)
      return true
    end
    state.get_server = function()
      return {}
    end
    bcfg.defaults.tab_bar, bcfg.defaults.buffer_bar, bcfg.defaults.group_bar = false, true, true
    tab_bar._reset()
    home = vim.api.nvim_get_current_tabpage()
    bufs_before = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      bufs_before[b] = true
    end
  end)

  after_each(function()
    control.send, control.broadcast, state.get_server = saved.send, saved.broadcast, saved.get_server
    vim.api.nvim_get_mode = saved.get_mode
    bcfg.defaults.tab_bar, bcfg.defaults.buffer_bar, bcfg.defaults.group_bar =
      saved.tab_bar, saved.buffer_bar, saved.group_bar
    vim.api.nvim_set_current_tabpage(home)
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    pcall(vim.api.nvim_tabpage_del_var, home, "bufs")
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not bufs_before[b] then
        vim.api.nvim_buf_delete(b, { force = true })
      end
    end
  end)

  --- A listed Markdown buffer named `name` in the current window; returns it.
  local function md_buffer(name)
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, name)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_win_set_buf(0, buf)
    tab_bar.record(vim.api.nvim_get_current_tabpage(), buf)
    return buf
  end

  ---@param list mdview.BufEntry[]
  ---@param buf integer
  ---@return mdview.BufEntry|nil
  local function entry(list, buf)
    for _, e in ipairs(list) do
      if e.id == buf then
        return e
      end
    end
    return nil
  end

  it("lists the listed buffers: name, previewable, modified, current", function()
    local a = md_buffer("mdview_spec_bufbar_a.md")
    local b = md_buffer("mdview_spec_bufbar_b.md")
    vim.api.nvim_buf_set_lines(a, 0, -1, false, { "changed" })
    local hidden = vim.api.nvim_create_buf(false, true)
    local list = tab_bar.buffer_list()
    assert.are.same(
      { a, "mdview_spec_bufbar_a.md", true, true, false },
      { entry(list, a).id, entry(list, a).name, entry(list, a).md, entry(list, a).modified, entry(list, a).current }
    )
    assert.is_true(entry(list, b).current)
    assert.is_false(entry(list, b).modified)
    assert.is_nil(entry(list, hidden))
  end)

  it("a click in the buffer bar shows that buffer in the current window", function()
    local a = md_buffer("mdview_spec_bufbar_click_a.md")
    md_buffer("mdview_spec_bufbar_click_b.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "b" .. a)
    assert.are.equal(a, vim.api.nvim_get_current_buf())
  end)

  it("a click with a pinned file tree focused shows the buffer in the editor window (no E1513)", function()
    local a = md_buffer("mdview_spec_bufbar_tree_a.md")
    md_buffer("mdview_spec_bufbar_tree_b.md")
    local editor = vim.api.nvim_get_current_win()
    vim.cmd("topleft vertical new")
    local tree = vim.api.nvim_get_current_win()
    vim.wo[tree].winfixbuf = true
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "b" .. a)
    assert.are.same({}, notes)
    assert.are.equal(a, vim.api.nvim_win_get_buf(editor))
    assert.are.equal(editor, vim.api.nvim_get_current_win())
    vim.wo[tree].winfixbuf = false
  end)

  it("a buffer click with the buffer bar off does nothing", function()
    local a = md_buffer("mdview_spec_bufbar_off_a.md")
    local b = md_buffer("mdview_spec_bufbar_off_b.md")
    bcfg.defaults.buffer_bar = false
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "b" .. a)
    assert.are.equal(b, vim.api.nvim_get_current_buf())
  end)

  it("a buffer wiped since the list was sent: nothing switches, the lists are sent again", function()
    local here = md_buffer("mdview_spec_bufbar_here.md")
    local gone = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_delete(gone, { force = true })
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "b" .. gone)
    assert.are.equal(here, vim.api.nvim_get_current_buf())
    assert.are.equal(1, #sent)
    assert.are.equal(ROOM, sent[1].room)
  end)

  it("groups the buffers by the tab they were shown in", function()
    local first_tab = vim.api.nvim_get_current_tabpage()
    local a = md_buffer("mdview_spec_group_a.md")
    local b = md_buffer("mdview_spec_group_b.md")
    vim.cmd("tabnew")
    local second_tab = vim.api.nvim_get_current_tabpage()
    local c = md_buffer("mdview_spec_group_c.md")
    local groups = tab_bar.group_list()
    assert.are.equal(2, #groups)
    assert.are.same({ first_tab, 1, false }, { groups[1].id, groups[1].nr, groups[1].current })
    assert.are.same({ second_tab, 2, true }, { groups[2].id, groups[2].nr, groups[2].current })
    assert.is_not_nil(entry(groups[1].buffers, a))
    assert.is_true(entry(groups[1].buffers, b).current) -- in front of that tab
    assert.is_nil(entry(groups[1].buffers, c))
    assert.is_true(entry(groups[2].buffers, c).current)
    assert.is_nil(entry(groups[2].buffers, a))
  end)

  it("a listed buffer never shown in a window belongs to the current tab right away", function()
    local a = md_buffer("mdview_spec_group_unshown_a.md")
    -- Listed, but in no window and never entered (`nvim a.md b.md`, `:badd`).
    local b = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(b, "mdview_spec_group_unshown_b.md")
    local groups = tab_bar.group_list()
    assert.is_not_nil(entry(groups[1].buffers, a))
    assert.is_not_nil(entry(groups[1].buffers, b))
    assert.is_false(entry(groups[1].buffers, b).current)
    -- It stays with that tab after another tab is entered.
    vim.cmd("tabnew")
    groups = tab_bar.group_list()
    assert.is_not_nil(entry(groups[1].buffers, b))
    assert.is_nil(entry(groups[2].buffers, b))
  end)

  it("lists the buffers of a group in buffer-number order, as :ls does", function()
    local a = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(a, "mdview_spec_group_order_a.md")
    local b = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(b, "mdview_spec_group_order_b.md")
    local c = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(c, "mdview_spec_group_order_c.md")
    -- Shown last first: the order they were shown in is not the order of Neovim.
    for _, buf in ipairs({ c, a, b }) do
      vim.api.nvim_win_set_buf(0, buf)
      tab_bar.record(vim.api.nvim_get_current_tabpage(), buf)
    end
    local ids = {}
    for _, e in ipairs(tab_bar.group_list()[1].buffers) do
      if e.id == a or e.id == b or e.id == c then
        ids[#ids + 1] = e.id
      end
    end
    assert.are.same({ a, b, c }, ids)
  end)

  --- The ids among `want` in the order `list` has them.
  local function ids_of(list, want)
    local keep, out = {}, {}
    for _, b in ipairs(want) do
      keep[b] = true
    end
    for _, e in ipairs(list) do
      if keep[e.id] then
        out[#out + 1] = e.id
      end
    end
    return out
  end

  it("a buffer moved in a bar stands there in both bars", function()
    local a = md_buffer("mdview_spec_move_a.md")
    local b = md_buffer("mdview_spec_move_b.md")
    local c = md_buffer("mdview_spec_move_c.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(c, a))
    assert.are.same({ c, a, b }, ids_of(tab_bar.buffer_list(), { a, b, c }))
    assert.are.same({ c, a, b }, ids_of(tab_bar.group_list()[1].buffers, { a, b, c }))
    -- 0: to the end
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:0"):format(c))
    assert.are.same({ a, b, c }, ids_of(tab_bar.buffer_list(), { a, b, c }))
  end)

  it("a buffer made after a move comes at the end", function()
    local a = md_buffer("mdview_spec_move_new_a.md")
    local b = md_buffer("mdview_spec_move_new_b.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(b, a))
    local n = md_buffer("mdview_spec_move_new_n.md")
    assert.are.same({ b, a, n }, ids_of(tab_bar.buffer_list(), { a, b, n }))
  end)

  it("a move of a wiped buffer, of 0, or onto itself, changes nothing and sends the lists again", function()
    local a = md_buffer("mdview_spec_move_gone_a.md")
    local b = md_buffer("mdview_spec_move_gone_b.md")
    local gone = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_delete(gone, { force = true })
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(gone, a))
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(b, b))
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(b, gone))
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:0:%d"):format(a)) -- 0 is no buffer here, not the current one
    assert.are.same({ a, b }, ids_of(tab_bar.buffer_list(), { a, b }))
    assert.are.equal(4, #sent)
  end)

  -- A tabline order (vim.t.bufs, as ui.nvim's and NvChad's buffer lines keep it)
  it("a tab with a tabline order lists its buffers in it, the others after them", function()
    local a = md_buffer("mdview_spec_tl_a.md")
    local b = md_buffer("mdview_spec_tl_b.md")
    local c = md_buffer("mdview_spec_tl_c.md")
    local d = md_buffer("mdview_spec_tl_d.md")
    local unlisted = vim.api.nvim_create_buf(false, true)
    -- Not a buffer, a wiped one, an unlisted one, a duplicate, not a number: left out.
    local gone = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_delete(gone, { force = true })
    vim.t.bufs = { c, 999999, gone, a, unlisted, c, "x", b }
    assert.are.same({ c, a, b }, tab_bar.tab_order(home))
    assert.are.same({ c, a, b, d }, ids_of(tab_bar.group_list()[1].buffers, { a, b, c, d }))
  end)

  it("a buffer in the tabline order belongs to its tab, also one it never showed", function()
    local a = md_buffer("mdview_spec_tl_own_a.md")
    vim.cmd("tabnew")
    local other = vim.api.nvim_get_current_tabpage()
    local x = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(x, "mdview_spec_tl_own_x.md")
    vim.api.nvim_win_set_buf(0, x)
    tab_bar.record(other, x)
    vim.t[other].bufs = { x, a }
    local groups = tab_bar.group_list()
    assert.are.same({ x, a }, ids_of(groups[2].buffers, { a, x }))
  end)

  it("a buffer only another tab's tabline order has is not given to the current tab", function()
    md_buffer("mdview_spec_tl_adopt_a.md")
    vim.cmd("tabnew")
    local other = vim.api.nvim_get_current_tabpage()
    vim.api.nvim_set_current_tabpage(home)
    local x = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(x, "mdview_spec_tl_adopt_x.md")
    vim.t[other].bufs = { x }
    local groups = tab_bar.group_list()
    assert.are.same({}, ids_of(groups[1].buffers, { x }))
    assert.are.same({ x }, ids_of(groups[2].buffers, { x }))
  end)

  it("without a tabline order the order stays that of :ls", function()
    local a = md_buffer("mdview_spec_tl_none_a.md")
    local b = md_buffer("mdview_spec_tl_none_b.md")
    assert.is_nil(tab_bar.tab_order(home))
    assert.are.same({ a, b }, ids_of(tab_bar.group_list()[1].buffers, { a, b }))
    assert.are.same({ a, b }, ids_of(tab_bar.buffer_list(), { a, b }))
  end)

  it("the buffer bar puts the current tab's tabline order first, then the rest", function()
    local a = md_buffer("mdview_spec_tl_bb_a.md")
    local b = md_buffer("mdview_spec_tl_bb_b.md")
    local c = md_buffer("mdview_spec_tl_bb_c.md")
    vim.t.bufs = { c, a }
    assert.are.same({ c, a, b }, ids_of(tab_bar.buffer_list(), { a, b, c }))
    -- Another tab's order is its own: there, it is that one.
    vim.cmd("tabnew")
    vim.t.bufs = { b, c }
    assert.are.same({ b, c, a }, ids_of(tab_bar.buffer_list(), { a, b, c }))
  end)

  it("a move in a bar goes into the tabline order too, redraws it and says so", function()
    local a = md_buffer("mdview_spec_tl_mv_a.md")
    local b = md_buffer("mdview_spec_tl_mv_b.md")
    local c = md_buffer("mdview_spec_tl_mv_c.md")
    vim.t.bufs = { a, b, c }
    local said = {}
    local id = vim.api.nvim_create_autocmd("User", {
      pattern = tab_bar.REORDERED,
      callback = function(ev)
        said[#said + 1] = ev.data.bufnr
      end,
    })
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(c, a))
    assert.are.same({ c, a, b }, vim.t.bufs)
    assert.are.same({ c, a, b }, ids_of(tab_bar.buffer_list(), { a, b, c }))
    assert.are.same({ c, a, b }, ids_of(tab_bar.group_list()[1].buffers, { a, b, c }))
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:0"):format(c))
    assert.are.same({ a, b, c }, vim.t.bufs)
    vim.api.nvim_del_autocmd(id)
    assert.are.same({ c, c }, said)
  end)

  it("a move in a group of another tab goes into that tab's tabline order", function()
    local a = md_buffer("mdview_spec_tl_tab_a.md")
    vim.t.bufs = { a }
    vim.cmd("tabnew")
    local other = vim.api.nvim_get_current_tabpage()
    local x = md_buffer("mdview_spec_tl_tab_x.md")
    local y = md_buffer("mdview_spec_tl_tab_y.md")
    vim.t[other].bufs = { x, y }
    vim.api.nvim_set_current_tabpage(home)
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:0:%d"):format(x, other))
    assert.are.same({ y, x }, vim.t[other].bufs)
    assert.are.same({ a }, vim.t[home].bufs)
  end)

  it("an order a reorder handler sets is the one the bars send", function()
    local a = md_buffer("mdview_spec_tl_host_a.md")
    local b = md_buffer("mdview_spec_tl_host_b.md")
    local c = md_buffer("mdview_spec_tl_host_c.md")
    vim.t.bufs = { a, b, c }
    -- A host that keeps an order of its own over the tabline (casedesk's grouping).
    local id = vim.api.nvim_create_autocmd("User", {
      pattern = tab_bar.REORDERED,
      callback = function()
        vim.t.bufs = { b, c, a }
      end,
    })
    sent = {}
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(c, a))
    local got = vim.wait(tab_bar.DEBOUNCE_MS * 20, function()
      return #sent > 0
    end)
    vim.api.nvim_del_autocmd(id)
    assert.is_true(got)
    assert.are.same({ b, c, a }, ids_of(sent[#sent].groups[1].buffers, { a, b, c }))
    assert.are.same({ b, c, a }, ids_of(sent[#sent].buffers, { a, b, c }))
  end)

  it("a move before a buffer outside the tabline order leaves that order alone", function()
    local a = md_buffer("mdview_spec_tl_out_a.md")
    local b = md_buffer("mdview_spec_tl_out_b.md")
    local c = md_buffer("mdview_spec_tl_out_c.md")
    vim.t.bufs = { a, b }
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(a, c))
    assert.are.same({ a, b }, vim.t.bufs)
  end)

  it("a buffer moved in the tabline (User UiTablineReordered) sends the lists again", function()
    md_buffer("mdview_spec_tl_ev_a.md")
    local group = vim.api.nvim_create_augroup("mdview_spec_tl_ev", { clear = true })
    tab_bar.attach(group)
    vim.wait(tab_bar.DEBOUNCE_MS * 10)
    local before = #sent
    vim.api.nvim_exec_autocmds("User", { pattern = tab_bar.REORDERED, modeline = false })
    local got = vim.wait(tab_bar.DEBOUNCE_MS * 20, function()
      return #sent > before
    end)
    vim.api.nvim_del_augroup_by_id(group)
    assert.is_true(got)
  end)

  it("a move needs the buffer or the group bar", function()
    local a = md_buffer("mdview_spec_move_off_a.md")
    local b = md_buffer("mdview_spec_move_off_b.md")
    bcfg.defaults.buffer_bar, bcfg.defaults.group_bar = false, false
    tab_bar.handle(ROOM, tab_bar.PREFIX .. ("move:%d:%d"):format(b, a))
    bcfg.defaults.buffer_bar = true
    assert.are.same({ a, b }, ids_of(tab_bar.buffer_list(), { a, b }))
  end)

  it("leaves wiped and unlisted buffers out of the groups", function()
    local a = md_buffer("mdview_spec_group_wipe_a.md")
    local b = md_buffer("mdview_spec_group_wipe_b.md")
    md_buffer("mdview_spec_group_wipe_c.md")
    vim.api.nvim_buf_delete(a, { force = true })
    vim.bo[b].buflisted = false
    local buffers = tab_bar.group_list()[1].buffers
    assert.is_nil(entry(buffers, a))
    assert.is_nil(entry(buffers, b))
  end)

  it("a click in the group bar switches to that tab and to that buffer there", function()
    local first_tab = vim.api.nvim_get_current_tabpage()
    local a = md_buffer("mdview_spec_group_click_a.md")
    md_buffer("mdview_spec_group_click_b.md")
    vim.cmd("tabnew")
    md_buffer("mdview_spec_group_click_c.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. first_tab .. "/" .. a)
    assert.are.equal(first_tab, vim.api.nvim_get_current_tabpage())
    assert.are.equal(a, vim.api.nvim_get_current_buf())
  end)

  it("a group click moves to the window that already shows the buffer", function()
    local a = md_buffer("mdview_spec_group_win_a.md")
    local left = vim.api.nvim_get_current_win()
    vim.cmd("vsplit")
    local b = md_buffer("mdview_spec_group_win_b.md")
    local right = vim.api.nvim_get_current_win()
    tab_bar.handle(ROOM, tab_bar.PREFIX .. vim.api.nvim_get_current_tabpage() .. "/" .. a)
    assert.are.equal(left, vim.api.nvim_get_current_win())
    assert.are.equal(b, vim.api.nvim_win_get_buf(right))
  end)

  it("the tab number at the head of a group switches tabs without the tab bar", function()
    local first_tab = vim.api.nvim_get_current_tabpage()
    vim.cmd("tabnew")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. first_tab)
    assert.are.equal(first_tab, vim.api.nvim_get_current_tabpage())
  end)

  it("takes only plain integers in a buffer or group click, without an error", function()
    local here = md_buffer("mdview_spec_group_odd.md")
    for _, odd in ipairs({ "b1e400", "b", "b-1", "1/", "/1", "1/x", "1/2/3", "b0x10" }) do
      local ok, err = pcall(tab_bar.handle, ROOM, tab_bar.PREFIX .. odd)
      assert(ok, odd .. ": " .. tostring(err))
    end
    assert.are.equal(here, vim.api.nvim_get_current_buf())
  end)

  it("while Neovim is not in Normal mode a buffer click stays put and says so", function()
    local a = md_buffer("mdview_spec_bufbar_busy_a.md")
    local b = md_buffer("mdview_spec_bufbar_busy_b.md")
    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "b" .. a)
    assert.are.equal(b, vim.api.nvim_get_current_buf())
    assert.are.equal(1, #notes)
    assert.are.equal("warn", kinds[1])
  end)

  it("the × closes a saved buffer; its window stays and shows the buffer used before", function()
    local a = md_buffer("mdview_spec_close_a.md")
    local b = md_buffer("mdview_spec_close_b.md")
    local win = vim.api.nvim_get_current_win()
    local wins = #vim.api.nvim_list_wins()
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "close:" .. b)
    assert.is_false(vim.bo[b].buflisted)
    assert.are.equal(wins, #vim.api.nvim_list_wins())
    assert.are.equal(a, vim.api.nvim_win_get_buf(win))
    assert.is_true(notes[1]:find("closed", 1, true) ~= nil)
    assert.are.equal("ok", kinds[1]) -- a success is shown green, not red
  end)

  it("the × does not close a buffer with unsaved changes, and says so", function()
    local a = md_buffer("mdview_spec_close_mod.md")
    vim.api.nvim_buf_set_lines(a, 0, -1, false, { "unsaved" })
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "close:" .. a)
    assert.is_true(vim.bo[a].buflisted)
    assert.are.same({ "unsaved" }, vim.api.nvim_buf_get_lines(a, 0, -1, false))
    assert.is_true(notes[1]:find("unsaved", 1, true) ~= nil)
    assert.are.equal("warn", kinds[1])
  end)

  it("discard closes it and drops the unsaved changes", function()
    md_buffer("mdview_spec_discard_keep.md")
    local a = md_buffer("mdview_spec_discard_mod.md")
    vim.api.nvim_buf_set_lines(a, 0, -1, false, { "unsaved" })
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "discard:" .. a)
    assert.is_false(vim.bo[a].buflisted)
    assert.is_false(vim.api.nvim_buf_is_loaded(a))
    assert.is_true(notes[1]:find("discarded", 1, true) ~= nil)
    assert.are.equal("ok", kinds[1])
  end)

  it("closing the only buffer leaves an empty one in its window", function()
    local was_listed = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      was_listed[b] = vim.bo[b].buflisted
      vim.bo[b].buflisted = false
    end
    local home_buf = vim.api.nvim_get_current_buf()
    local a = md_buffer("mdview_spec_close_only.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "close:" .. a)
    local empty = vim.api.nvim_get_current_buf()
    assert.is_false(vim.bo[a].buflisted)
    assert.are_not.equal(a, empty)
    assert.is_true(vim.bo[empty].buflisted)
    assert.are.equal("", vim.api.nvim_buf_get_name(empty))
    -- Back as it was: the empty buffer goes, the others are listed again.
    for b, listed in pairs(was_listed) do
      vim.bo[b].buflisted = listed
    end
    vim.api.nvim_win_set_buf(0, home_buf)
    vim.api.nvim_buf_delete(empty, { force = true })
  end)

  it("closing needs the buffer or group bar, Normal mode, and a live buffer", function()
    local a = md_buffer("mdview_spec_close_gate.md")
    bcfg.defaults.buffer_bar, bcfg.defaults.group_bar = false, false
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "close:" .. a)
    assert.is_true(vim.bo[a].buflisted)
    bcfg.defaults.buffer_bar = true
    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "close:" .. a)
    assert.is_true(vim.bo[a].buflisted)
    vim.api.nvim_get_mode = saved.get_mode
    for _, odd in ipairs({ "close:x", "close:", "discard:1e400", "close:99999999999999" }) do
      local ok, err = pcall(tab_bar.handle, ROOM, tab_bar.PREFIX .. odd)
      assert(ok, odd .. ": " .. tostring(err))
    end
    assert.is_true(vim.bo[a].buflisted)
  end)

  it("sends each bar that is on, false for each that is off", function()
    md_buffer("mdview_spec_bufbar_fields.md")
    tab_bar.push()
    assert.are.equal(1, #sent)
    assert.is_false(sent[1].tabs)
    assert.are.equal("table", type(sent[1].buffers))
    assert.are.equal("table", type(sent[1].groups))
  end)

  it(":MDView bufferbar off removes only the buffer bar", function()
    require("mdview.bindings.usrcmds.tabbar").run("off", "bufferbar")
    assert.is_false(bcfg.defaults.buffer_bar)
    assert.is_true(bcfg.defaults.group_bar)
    assert.are.same({ { room = "*", buffers = false } }, sent)
  end)

  it(":MDView groupbar toggles the group bar", function()
    require("mdview.bindings.usrcmds.tabbar").run(nil, "groupbar")
    assert.is_false(bcfg.defaults.group_bar)
    require("mdview.bindings.usrcmds.tabbar").run("on", "groupbar")
    assert.is_true(bcfg.defaults.group_bar)
  end)
end)
