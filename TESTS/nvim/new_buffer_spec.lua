---@module 'tests.nvim.new_buffer_spec'
-- "Open in a new Neovim buffer" from the Copy menu (core/new_buffer): the
-- request over /nav, the lines it takes, and where the new buffer goes.

---@diagnostic disable: undefined-global, duplicate-set-field

local new_buffer = require("mdview.core.new_buffer")
local control = require("mdview.adapter.control")
local inbound = require("mdview.adapter.inbound_poll")
local live_push = require("mdview.bindings.autocmds.live_push")
local normalize = require("mdview.helper.normalize")
local ws_client = require("mdview.adapter.ws_client")

describe("a new buffer from the preview", function()
  local saved, notes, home, bufs_before, source, room, dir

  before_each(function()
    saved = {
      send = control.send,
      shown = live_push.shown_document,
      get_mode = vim.api.nvim_get_mode,
      send_doc = ws_client.send_doc,
    }
    -- A tab that is behind is told again what it shows: not over the net here.
    ws_client.send_doc = function()
      return true
    end
    notes = {}
    control.send = function(fields)
      if fields.notice then
        notes[#notes + 1] = fields.notice
      end
      return true
    end
    home = vim.api.nvim_get_current_tabpage()
    bufs_before = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      bufs_before[b] = true
    end
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    source = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(source, dir .. "/notes.md")
    vim.bo[source].filetype = "markdown"
    vim.api.nvim_buf_set_lines(source, 0, -1, false, { "# Title", "", "one", "two", "", "- [ ] three" })
    vim.api.nvim_win_set_buf(0, source)
    room = normalize.path(vim.api.nvim_buf_get_name(source))
    live_push.shown_document = function(key)
      return key == room and room or nil
    end
  end)

  after_each(function()
    control.send, live_push.shown_document = saved.send, saved.shown
    ws_client.send_doc = saved.send_doc
    vim.api.nvim_get_mode = saved.get_mode
    vim.api.nvim_set_current_tabpage(home)
    vim.cmd("silent! tabonly!")
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not bufs_before[b] then
        vim.api.nvim_buf_delete(b, { force = true })
      end
    end
    vim.fn.delete(dir, "rf")
  end)

  it("parses the line range and the document, 0:0 for the whole document", function()
    local range, doc = new_buffer.parse("mdview-newbuf:3:4:C:/x/notes.md")
    assert.are.same({ first = 3, last = 4 }, range)
    assert.are.equal("C:/x/notes.md", doc)
    range, doc = new_buffer.parse("mdview-newbuf:0:0:")
    assert.is_false(range)
    assert.are.equal("", doc)
    for _, odd in ipairs({ "mdview-newbuf:4:3:x", "mdview-newbuf:0:3:x", "mdview-newbuf:1e4:5:x", "mdview-newbuf:1:2" }) do
      assert.is_nil((new_buffer.parse(odd)), odd)
    end
  end)

  it("opens the source lines in a new buffer in the current window, named next to the source", function()
    local tabs = #vim.api.nvim_list_tabpages()
    local win = vim.api.nvim_get_current_win()
    inbound._handle_nav(room, "mdview-newbuf:3:4:" .. room)
    assert.are.equal(tabs, #vim.api.nvim_list_tabpages())
    assert.are.equal(win, vim.api.nvim_get_current_win())
    assert.is_true(vim.api.nvim_buf_is_loaded(source)) -- the source stays, hidden
    local buf = vim.api.nvim_get_current_buf()
    assert.are_not.equal(source, buf)
    assert.are.same({ "one", "two" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    assert.are.equal("markdown", vim.bo[buf].filetype)
    assert.are.equal("notes-copy.md", vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t"))
    -- Both sides resolved: on macOS /tmp is a link to /private/tmp, and a buffer name is resolved.
    local real = function(p)
      return normalize.path(vim.uv.fs_realpath(p) or p)
    end
    assert.are.equal(real(dir), real(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":h")))
    assert.is_true(vim.bo[buf].modified)
    assert.are.equal(0, vim.fn.filereadable(vim.api.nvim_buf_get_name(buf)))
    assert.is_true(notes[1]:find("notes-copy.md", 1, true) ~= nil)
  end)

  it("opens it in a tab of its own for mdview-newtab", function()
    local tabs = #vim.api.nvim_list_tabpages()
    inbound._handle_nav(room, "mdview-newtab:3:4:" .. room)
    assert.are.equal(tabs + 1, #vim.api.nvim_list_tabpages())
    assert.are.same({ "one", "two" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    vim.api.nvim_set_current_tabpage(home)
    assert.are.equal(source, vim.api.nvim_get_current_buf()) -- the old tab keeps its buffer
  end)

  it("tells window and tab apart in the request", function()
    assert.are.equal("window", select(3, new_buffer.parse("mdview-newbuf:1:2:x")))
    assert.are.equal("tab", select(3, new_buffer.parse("mdview-newtab:0:0:x")))
    assert.is_true(new_buffer.is_request("mdview-newtab:1:1:"))
    assert.is_false(new_buffer.is_request("mdview-newtabs:1:1:"))
  end)

  it("a buffer it cannot show is not left behind", function()
    local before = #vim.api.nvim_list_bufs()
    local ok = pcall(new_buffer.open, { "x" }, vim.api.nvim_buf_get_name(source), "window")
    assert.is_true(ok)
    -- The window cannot leave a modified buffer under 'nohidden'.
    vim.bo.modified = true
    vim.o.hidden = false
    local ok2, err = pcall(new_buffer.open, { "y" }, vim.api.nvim_buf_get_name(source), "window")
    vim.o.hidden = true
    vim.bo.modified = false
    assert.is_false(ok2)
    assert.is_truthy(tostring(err):find("E37", 1, true))
    assert.are.equal(before + 1, #vim.api.nvim_list_bufs())
  end)

  it("is named and a Markdown buffer by the time it is entered, so the preview follows it", function()
    local entered = {}
    local id = vim.api.nvim_create_autocmd("BufEnter", {
      callback = function(ev)
        entered[#entered + 1] = {
          name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(ev.buf), ":t"),
          ft = vim.bo[ev.buf].filetype,
        }
      end,
    })
    inbound._handle_nav(room, "mdview-newbuf:3:4:" .. room)
    vim.api.nvim_del_autocmd(id)
    assert.are.same({ { name = "notes-copy.md", ft = "markdown" } }, entered)
  end)

  it("takes the whole document for 0:0, and a range past the end only up to it", function()
    inbound._handle_nav(room, "mdview-newbuf:0:0:")
    assert.are.equal(6, vim.api.nvim_buf_line_count(0))
    vim.api.nvim_set_current_tabpage(home)
    inbound._handle_nav(room, "mdview-newbuf:5:99:" .. room)
    assert.are.same({ "", "- [ ] three" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it("picks a name that is neither a file nor a buffer", function()
    vim.fn.writefile({ "x" }, dir .. "/notes-copy.md")
    inbound._handle_nav(room, "mdview-newbuf:1:1:" .. room)
    assert.are.equal("notes-copy-2.md", vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t"))
    vim.api.nvim_set_current_tabpage(home)
    inbound._handle_nav(room, "mdview-newbuf:1:1:" .. room)
    assert.are.equal("notes-copy-3.md", vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t"))
  end)

  it("refuses when the tab shows another document, and says why", function()
    local tabs = #vim.api.nvim_list_tabpages()
    inbound._handle_nav(room, "mdview-newbuf:1:2:" .. room .. ".other")
    inbound._handle_nav("not-a-room", "mdview-newbuf:1:2:")
    assert.are.equal(tabs, #vim.api.nvim_list_tabpages())
    assert.are.equal(source, vim.api.nvim_get_current_buf())
    assert.are.equal(2, #notes)
  end)

  it("while Neovim is not in Normal mode it opens nothing and says so", function()
    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    local tabs = #vim.api.nvim_list_tabpages()
    inbound._handle_nav(room, "mdview-newbuf:1:2:" .. room)
    assert.are.equal(tabs, #vim.api.nvim_list_tabpages())
    assert.are.equal(source, vim.api.nvim_get_current_buf())
    assert.is_true(notes[1]:find("busy", 1, true) ~= nil)
  end)
end)
