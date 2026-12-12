---@module 'tests.nvim.file_picker_spec'
-- "Open…" in the buffer and group bars (core/file_picker, reached through
-- core/tab_bar): the files of the cwd Neovim sends, and which of them a pick
-- from the browser may open.

---@diagnostic disable: undefined-global, duplicate-set-field

local tab_bar = require("mdview.core.tab_bar")
local picker = require("mdview.core.file_picker")
local control = require("mdview.adapter.control")
local state = require("mdview.core.state")
local bcfg = require("mdview.config.browser")

local ROOM = "room.md"

describe("Open… of the bars", function()
  local saved, sent, notes, dir, cwd_before, bufs_before

  local function write(rel, lines)
    local path = vim.fs.joinpath(dir, rel)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines or { "# " .. rel }, path)
    return path
  end

  local function same_file(a, b)
    return vim.uv.fs_realpath(a) == vim.uv.fs_realpath(b)
  end

  before_each(function()
    saved = {
      send = control.send,
      get_server = state.get_server,
      get_mode = vim.api.nvim_get_mode,
      buffer_bar = bcfg.defaults.buffer_bar,
      group_bar = bcfg.defaults.group_bar,
    }
    sent, notes = {}, {}
    control.send = function(fields, room)
      if fields.notice then
        notes[#notes + 1] = fields.notice
      else
        sent[#sent + 1] = vim.tbl_extend("force", { room = room }, fields)
      end
      return true
    end
    state.get_server = function()
      return {}
    end
    bcfg.defaults.buffer_bar, bcfg.defaults.group_bar = true, false
    picker._reset()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    -- Resolved, as getcwd() reports it after :cd (macOS: /tmp is a link to /private/tmp).
    dir = vim.uv.fs_realpath(dir) or dir
    cwd_before = vim.fn.getcwd()
    vim.cmd.cd(vim.fn.fnameescape(dir))
    bufs_before = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      bufs_before[b] = true
    end
    -- An empty buffer of this case: `:edit` reuses an empty, unnamed one, and
    -- what the file's filetype sets up there goes with it afterwards.
    vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(true, false))
  end)

  after_each(function()
    control.send, state.get_server = saved.send, saved.get_server
    vim.api.nvim_get_mode = saved.get_mode
    bcfg.defaults.buffer_bar, bcfg.defaults.group_bar = saved.buffer_bar, saved.group_bar
    vim.cmd.cd(vim.fn.fnameescape(cwd_before))
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not bufs_before[b] then
        pcall(vim.api.nvim_buf_delete, b, { force = true })
      end
    end
    vim.fn.delete(dir, "rf")
  end)

  it("sends the files of the cwd, sorted, without hidden ones and node_modules", function()
    write("b.md")
    write("A.md")
    write("docs/guide.md")
    write(".hidden.md")
    write(".git/config")
    write("node_modules/pkg/readme.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    assert.are.equal(1, #sent)
    assert.are.equal(ROOM, sent[1].room)
    assert.are.same({ "A.md", "b.md", "docs/guide.md" }, sent[1].files.list)
    assert.is_false(sent[1].files.truncated)
    assert.are.equal(vim.fn.fnamemodify(dir, ":~"), sent[1].files.cwd)
  end)

  it("stops at MAX_FILES and says the list is cut", function()
    local max = picker.MAX_FILES
    picker.MAX_FILES = 3
    for i = 1, 5 do
      write(("f%d.md"):format(i))
    end
    local ok, err = pcall(tab_bar.handle, ROOM, tab_bar.PREFIX .. "files")
    picker.MAX_FILES = max
    assert(ok, err)
    assert.are.equal(3, #sent[1].files.list)
    assert.is_true(sent[1].files.truncated)
  end)

  it("opens an offered file in the current window", function()
    local path = write("docs/guide.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:docs%2Fguide.md")
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), path))
    assert.are.same({}, notes)
  end)

  it("opens a name with spaces and non-ASCII characters", function()
    local path = write("a b/ü&x.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a%20b%2F%C3%BC%26x.md")
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), path))
  end)

  it("opens nothing that was not offered to that room, and says so", function()
    write("a.md")
    local outside = vim.fn.tempname() .. ".md"
    vim.fn.writefile({ "# secret" }, outside)
    local before = vim.api.nvim_get_current_buf()
    -- nothing offered yet
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    -- offered to another room only
    tab_bar.handle("other.md", tab_bar.PREFIX .. "open:a.md")
    -- outside the cwd, by a relative or an absolute name
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:..%2F" .. vim.fs.basename(outside))
    local encoded = outside:gsub("[^%w%-%._~]", function(c)
      return ("%%%02X"):format(c:byte())
    end)
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:" .. encoded)
    -- malformed encoding
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a%2")
    vim.fn.delete(outside)
    assert.are.equal(before, vim.api.nvim_get_current_buf())
    assert.are.equal(5, #notes)
    for _, n in ipairs(notes) do
      assert.is_truthy(n:find("^Not opened: "), n)
    end
  end)

  it("opens nothing a symlink leads out of the cwd to", function()
    local outside = vim.fn.tempname()
    vim.fn.mkdir(outside, "p")
    vim.fn.writefile({ "# secret" }, vim.fs.joinpath(outside, "secret.md"))
    local ok = vim.uv.fs_symlink(outside, vim.fs.joinpath(dir, "link"), { dir = true, junction = true })
    if not ok then
      vim.fn.delete(outside, "rf")
      print("n/a  no symlink or junction can be made here")
      return
    end
    -- what the walk offers, or what a page could name inside the offered list
    picker._reset()
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    local offered = vim.tbl_contains(sent[1].files.list, "link/secret.md")
    local before = vim.api.nvim_get_current_buf()
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:link%2Fsecret.md")
    vim.fn.delete(outside, "rf")
    assert.are.equal(before, vim.api.nvim_get_current_buf())
    assert.are.equal(1, #notes)
    assert.is_truthy(notes[1]:find(offered and "outside" or "not in the list", 1, true), notes[1])
  end)

  it("while Neovim is not in Normal mode it stays put and says so", function()
    write("a.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    local before = vim.api.nvim_get_current_buf()
    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md")
    assert.are.equal(before, vim.api.nvim_get_current_buf())
    assert.is_truthy(notes[1]:find("busy", 1, true))
  end)

  it("needs the buffer or the group bar", function()
    write("a.md")
    bcfg.defaults.buffer_bar = false
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    assert.are.equal(0, #sent)
    bcfg.defaults.group_bar = true
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    assert.are.equal(1, #sent)
  end)

  it("decodes percent-encoding and refuses a malformed one", function()
    assert.are.equal("a b/ü.md", picker.decode("a%20b%2F%C3%BC.md"))
    assert.are.equal("plain.md", picker.decode("plain.md"))
    assert.is_nil(picker.decode("a%2"))
    assert.is_nil(picker.decode("a%zz"))
  end)
end)
