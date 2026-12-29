---@module 'tests.nvim.file_picker_spec'
-- The file explorer of the bars (core/file_picker, reached through
-- core/tab_bar): the files of the cwd, of the case folder or of a folder typed
-- in that Neovim sends, and which of them a pick from the browser may open.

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
      case_dir = bcfg.defaults.case_dir,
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
    bcfg.defaults.case_dir = saved.case_dir
    vim.cmd.cd(vim.fn.fnameescape(cwd_before))
    pcall(vim.cmd, "silent! tabonly | silent! only")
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

  it("opens in an editor window when the current one is a pinned file tree (no E1513)", function()
    local path = write("docs/guide.md")
    local editor = vim.api.nvim_get_current_win()
    vim.cmd("topleft vertical new")
    local tree = vim.api.nvim_get_current_win()
    vim.wo[tree].winfixbuf = true
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:docs%2Fguide.md")
    assert.are.same({}, notes)
    assert.is_true(same_file(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(editor)), path))
    assert.are.equal(editor, vim.api.nvim_get_current_win())
    assert.are.equal("", vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tree)))
  end)

  it("opens an offered file in a new tab, a split or the current window, and goes there", function()
    local path = write("docs/guide.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")

    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:docs%2Fguide.md:tab")
    assert.are.equal(2, #vim.api.nvim_list_tabpages())
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), path))
    vim.cmd.tabclose()

    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:docs%2Fguide.md:split")
    assert.are.equal(2, #vim.api.nvim_tabpage_list_wins(0))
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), path))
    vim.cmd.close()
    assert.is_false(same_file(vim.api.nvim_buf_get_name(0), path))

    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:docs%2Fguide.md:buffer")
    assert.are.equal(1, #vim.api.nvim_list_tabpages())
    assert.are.equal(1, #vim.api.nvim_tabpage_list_wins(0))
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), path), "Buffer shows the file too")
    assert.are.same({}, notes)
  end)

  describe("in the background", function()
    --- The events a pick fires that say somebody switched.
    local function switches(fn)
      local seen = {}
      local id = vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TabEnter" }, {
        callback = function(ev)
          -- Reading a file into a buffer no window shows goes through Neovim's own throwaway window.
          if vim.fn.win_gettype() ~= "autocmd" then
            seen[#seen + 1] = ev.event
          end
        end,
      })
      local ok, err = pcall(fn)
      vim.api.nvim_del_autocmd(id)
      assert(ok, err)
      return seen
    end

    local function find(path)
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[b].buflisted and same_file(vim.api.nvim_buf_get_name(b), path) then
          return b
        end
      end
    end

    for _, case in ipairs({
      { where = ":tab", tabs = 2, wins = 1 },
      { where = ":split", tabs = 1, wins = 2 },
      { where = ":buffer", tabs = 1, wins = 1 },
      { where = "", tabs = 1, wins = 1 },
    }) do
      it(("opens the file, and Neovim stays where it is (open:<path>%s:bg)"):format(case.where), function()
        local path = write("docs/guide.md")
        local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
        tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
        local seen = switches(function()
          tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:docs%2Fguide.md" .. case.where .. ":bg")
        end)
        assert.are.same({}, notes)
        assert.are.same({}, seen, "nothing that follows the current buffer is told of a switch")
        assert.are.equal(win, vim.api.nvim_get_current_win())
        assert.are.equal(buf, vim.api.nvim_get_current_buf())
        assert.are.equal(case.tabs, #vim.api.nvim_list_tabpages())
        assert.are.equal(case.wins, #vim.api.nvim_tabpage_list_wins(0))
        assert.are.equal("", vim.o.eventignore)
        local opened = assert(find(path), "the file is a listed buffer")
        if case.tabs + case.wins > 2 then
          assert.are.equal(1, #vim.fn.win_findbuf(opened), "a window shows it")
          assert.are.same({ "# docs/guide.md" }, vim.api.nvim_buf_get_lines(opened, 0, -1, false))
        end
      end)
    end

    it("goes back to the pinned file tree it was asked from", function()
      local path = write("a.md")
      local editor = vim.api.nvim_get_current_win()
      vim.cmd("topleft vertical new")
      local tree = vim.api.nvim_get_current_win()
      vim.wo[tree].winfixbuf = true
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md:split:bg")
      local back = vim.api.nvim_get_current_win()
      vim.api.nvim_win_close(tree, true)
      vim.api.nvim_set_current_win(editor)
      assert.are.same({}, notes)
      assert.are.equal(tree, back)
      assert.are.equal(1, #vim.fn.win_findbuf(assert(find(path))))
    end)

    it("keeps 'eventignore' as it was, also when the file cannot be opened", function()
      write("a.md")
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      local win = vim.api.nvim_get_current_win()
      local split = picker.WHERE.split
      vim.o.eventignore = "CursorHold"
      picker.WHERE.split = function()
        vim.cmd("split")
        error("no room")
      end
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md:split:bg")
      picker.WHERE.split = split
      local after = vim.o.eventignore
      vim.o.eventignore = ""
      assert.are.equal("CursorHold", after)
      assert.are.equal(win, vim.api.nvim_get_current_win())
      assert.are.equal(1, #notes)
      assert.is_truthy(notes[1]:find("no room", 1, true), notes[1])
    end)

    it("opens nothing that was not offered", function()
      write("a.md")
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      for _, request in ipairs({ "b.md:bg", "b.md:tab:bg", "a.md:bg:tab", "a.md:window:bg" }) do
        tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:" .. request)
      end
      assert.are.equal(4, #notes)
      assert.are.equal(1, #vim.api.nvim_list_tabpages())
    end)
  end)

  describe("the files that are open as buffers", function()
    --- What the page was told last: "path" -> { id, modified }, and the paths in order.
    local function told()
      local last
      for _, fields in ipairs(sent) do
        last = fields.openFiles or last
      end
      return last
    end

    local function paths()
      local open = told()
      return open and vim.tbl_map(function(f)
        return f.path
      end, open.open)
    end

    local function badd(path)
      vim.cmd.badd(vim.fn.fnameescape(path))
      return vim.fn.bufnr(path)
    end

    it("are told right after the list, with their buffer and unsaved changes", function()
      local a, b = write("a.md"), write("docs/b.md")
      write("c.md")
      badd(a)
      vim.cmd.edit(vim.fn.fnameescape(b))
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      assert.are.equal(2, #sent)
      assert.is_nil(sent[1].openFiles)
      assert.are.equal(ROOM, sent[2].room)
      assert.are.same({
        cwd = sent[1].files.cwd,
        open = {
          -- By buffer number: `:edit` took the empty buffer of this case over.
          { path = "docs/b.md", id = vim.api.nvim_get_current_buf(), modified = true },
          { path = "a.md", id = vim.fn.bufnr(a), modified = false },
        },
      }, sent[2].openFiles)
    end)

    it("are not told when none is open, nor an unlisted or special buffer or one of another folder", function()
      local a, b = write("a.md"), write("b.md")
      write("sub/c.md")
      vim.bo[badd(a)].buflisted = false
      vim.bo[badd(b)].buftype = "nofile"
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      assert.are.equal(1, #sent)
      badd(write("other.md"))
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:sub")
      assert.are.equal(2, #sent)
      assert.is_nil(told())
    end)

    it("follow every change, without the names again and without a word when nothing changed", function()
      local a = write("a.md")
      local before = write("b.md")
      vim.cmd.edit(vim.fn.fnameescape(before))
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      assert.are.same({ "b.md" }, paths())
      local n = #sent
      picker.refresh()
      assert.are.equal(n, #sent, "nothing changed")
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md:bg")
      picker.refresh()
      assert.are.equal(n + 1, #sent)
      assert.is_nil(sent[#sent].files)
      assert.are.same({ "b.md", "a.md" }, paths())
      vim.bo[vim.fn.bufnr(a)].modified = true
      picker.refresh()
      assert.is_true(told().open[2].modified)
      vim.cmd("bdelete! " .. vim.fn.bufnr(a))
      picker.refresh()
      assert.are.same({ "b.md" }, paths())
    end)

    it("are sent along with the lists of the bars", function()
      local a = write("a.md")
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      badd(a)
      tab_bar.push()
      assert.are.same({ "a.md" }, paths())
      -- A page that asks is told also when nothing changed.
      sent = {}
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "refresh")
      assert.are.same({ "a.md" }, paths())
    end)

    it("closes one through the messages of the bars; unsaved changes only when discarded", function()
      local a = write("a.md")
      vim.cmd.edit(vim.fn.fnameescape(a))
      local win = vim.api.nvim_get_current_win()
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      local id = told().open[1].id
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "close:" .. id)
      assert.is_true(vim.bo[id].buflisted)
      assert.is_true(told().open[1].modified, "the page learns why")
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "discard:" .. id)
      picker.refresh()
      assert.are.same({}, paths())
      assert.is_true(vim.api.nvim_win_is_valid(win))
    end)

    it("are found under the name of a link and of the file it leads to", function()
      local a = write("a.md")
      if not vim.uv.fs_symlink(a, vim.fs.joinpath(dir, "link.md")) then
        print("n/a  no symlink can be made here")
        return
      end
      badd(a)
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      local got = paths()
      table.sort(got)
      assert.are.same({ "a.md", "link.md" }, got)
    end)

    it("are found when the folder is reached through a link", function()
      local a = write("real/a.md")
      if not vim.uv.fs_symlink(vim.fs.joinpath(dir, "real"), vim.fs.joinpath(dir, "alias"), { junction = true }) then
        print("n/a  no symlink or junction can be made here")
        return
      end
      badd(a)
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:alias")
      assert.are.same({ "a.md" }, sent[1].files.list)
      assert.are.same({ "a.md" }, paths())
    end)

    it("are found by their path alone when the file is gone, a $ in it taken as it is", function()
      local gone = write("sub/$MDVIEW_SPEC_NAME.md")
      vim.env.MDVIEW_SPEC_NAME = "other"
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      local buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_name(buf, gone)
      vim.fn.delete(gone)
      picker.refresh()
      vim.env.MDVIEW_SPEC_NAME = nil
      assert.are.same({ "sub/$MDVIEW_SPEC_NAME.md" }, paths())
    end)

    it("are found in another spelling of case on Windows, also when the file is gone", function()
      if vim.fn.has("win32") ~= 1 then
        print("n/a  paths differ by case here")
        return
      end
      write("Docs/Guide.md")
      local gone = write("Docs/Gone.md")
      badd(vim.fs.joinpath(dir, "Docs/Guide.md"):upper())
      badd(gone:upper())
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      assert.are.same({ "Docs/Guide.md", "Docs/Gone.md" }, paths())
      vim.fn.delete(gone)
      picker.refresh(ROOM)
      assert.are.same({ "Docs/Guide.md", "Docs/Gone.md" }, paths())
    end)

    it("are at most MAX_OPEN", function()
      local max = picker.MAX_OPEN
      picker.MAX_OPEN = 2
      for i = 1, 4 do
        badd(write(("f%d.md"):format(i)))
      end
      local ok, err = pcall(tab_bar.handle, ROOM, tab_bar.PREFIX .. "files")
      picker.MAX_OPEN = max
      assert(ok, err)
      assert.are.same({ "f1.md", "f2.md" }, paths())
    end)

    it("go to each preview with a list of its own, only to those that still have a tab", function()
      local a = write("a.md")
      local ws_client = require("mdview.adapter.ws_client")
      local tab_rooms = ws_client.tab_rooms
      ws_client.tab_rooms = function(cb)
        cb({ "other.md" })
      end
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
      tab_bar.handle("other.md", tab_bar.PREFIX .. "files")
      sent = {}
      badd(a)
      local ok, err = pcall(picker.refresh)
      ws_client.tab_rooms = tab_rooms
      assert(ok, err)
      assert.are.equal(1, #sent)
      assert.are.equal("other.md", sent[1].room)
    end)
  end)

  it("treats an unknown place as part of the name, so it is not offered", function()
    write("a.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md:window")
    assert.are.equal(1, #notes)
    assert.is_truthy(notes[1]:find("^Not opened: "))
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

  it("opens a file when the folder listed is the root of the drive", function()
    local path = write("a.md")
    local root = path:match("^%a:/") or "/"
    local rel = path:sub(#root + 1)
    -- The walk is a stand-in: the real one would list the whole drive.
    local list = picker.list
    picker.list = function()
      return { rel }, false, {}
    end
    picker.send(ROOM, root)
    picker.list = list
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:" .. require("mdview.helper.uri").encode(rel, "rfc2396"))
    assert.are.same({}, notes)
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), path))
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

  it("the button of the busy message leaves visual mode and opens the file, with no second pick", function()
    local path = write("a.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "x" })
    vim.cmd("normal! v")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md")
    assert.are.equal("v", vim.api.nvim_get_mode().mode)
    assert.is_false(same_file(vim.api.nvim_buf_get_name(0), path))
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "act:normal")
    assert.are.equal("n", vim.api.nvim_get_mode().mode)
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), path))
  end)

  it("the button of the busy message carries out the same kind of pick, in the background too", function()
    local path = write("a.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    local before = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "x" })
    vim.cmd("normal! v")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md:tab:bg")
    assert.are.equal(1, #vim.api.nvim_list_tabpages())
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "act:normal")
    assert.are.equal("n", vim.api.nvim_get_mode().mode)
    assert.are.equal(2, #vim.api.nvim_list_tabpages())
    assert.are.equal(before, vim.api.nvim_get_current_buf())
    local other = vim.api.nvim_list_tabpages()[2]
    assert.is_true(
      same_file(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(vim.api.nvim_tabpage_get_win(other))), path)
    )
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

  local function enc(s)
    return (s:gsub("[^%w%-%._~]", function(c)
      return ("%%%02X"):format(c:byte())
    end))
  end

  it("lists the case folder for the case icon, and opens a file of it", function()
    local path = write("Cases/2026-001/notes.md")
    write("elsewhere.md")
    bcfg.defaults.case_dir = vim.fs.joinpath(dir, "Cases")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:case")
    assert.are.same({ "2026-001/notes.md" }, sent[1].files.list)
    assert.are.equal(vim.fn.fnamemodify(vim.fs.joinpath(dir, "Cases"), ":~"), sent[1].files.cwd)
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:" .. enc("2026-001/notes.md"))
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), path))
    assert.are.same({}, notes)
  end)

  it("expands ~ and $VARS in the case folder", function()
    write("Cases/a.md")
    vim.env.MDVIEW_SPEC_CASES = vim.fs.joinpath(dir, "Cases")
    bcfg.defaults.case_dir = "$MDVIEW_SPEC_CASES"
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:case")
    vim.env.MDVIEW_SPEC_CASES = nil
    assert.are.same({ "a.md" }, sent[1] and sent[1].files.list)
  end)

  it("takes a relative case folder from the cwd, whatever was shown before", function()
    write("Cases/a.md")
    write("sub/Cases/wrong.md")
    bcfg.defaults.case_dir = "Cases"
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:sub")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:case")
    assert.are.same({ "a.md" }, sent[2].files.list)
  end)

  it("without a case folder, or one that is gone, lists nothing and says so", function()
    bcfg.defaults.case_dir = nil
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:case")
    bcfg.defaults.case_dir = vim.fs.joinpath(dir, "no-such-folder")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:case")
    assert.are.equal(0, #sent)
    assert.are.equal(2, #notes)
    assert.is_truthy(notes[1]:find("browser.case_dir", 1, true), notes[1])
    assert.is_truthy(notes[2]:find("not a folder", 1, true), notes[2])
  end)

  it("lists a folder typed in, absolute or relative to the one shown", function()
    write("top.md")
    write("sub/deeper/x.md")
    write("other/y.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:" .. enc(vim.fs.joinpath(dir, "sub")))
    assert.are.same({ "deeper/x.md" }, sent[1].files.list)
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:" .. enc("../other"))
    assert.are.same({ "y.md" }, sent[2].files.list)
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:y.md")
    assert.is_true(same_file(vim.api.nvim_buf_get_name(0), vim.fs.joinpath(dir, "other/y.md")))
    assert.are.same({}, notes)
  end)

  it("opens only from the folder listed last", function()
    write("a.md")
    write("sub/b.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:sub")
    local before = vim.api.nvim_get_current_buf()
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md")
    assert.are.equal(before, vim.api.nvim_get_current_buf())
    assert.is_truthy(notes[1]:find("not in the list", 1, true), notes[1])
  end)

  it("refuses a typed-in folder that is none, or a malformed name", function()
    write("a.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:a.md")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:nope")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:a%2")
    tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:dir:")
    assert.are.equal(0, #sent)
    assert.are.equal(4, #notes)
    for _, n in ipairs(notes) do
      assert.is_truthy(n:find("^Not listed: "), n)
    end
  end)

  describe("the folder of the document", function()
    local live = require("mdview.bindings.autocmds.live_push")
    local ws = require("mdview.adapter.ws_client")
    local send_doc

    before_each(function()
      send_doc = ws.send_doc
      ws.send_doc = function() end
      live._last_doc = {}
    end)
    after_each(function()
      ws.send_doc = send_doc
      live._last_doc = {}
    end)

    local function label(path)
      return (vim.fn.fnamemodify(path, ":~"):gsub("\\", "/"))
    end
    local function show(path)
      live.announce_document(ROOM, vim.fs.normalize(path))
    end
    local function ask(what)
      tab_bar.handle(ROOM, tab_bar.PREFIX .. what)
      for i = #sent, 1, -1 do -- `openFiles` may come after it
        if sent[i].files then
          return sent[i].files
        end
      end
    end

    it("is named with the list of the cwd, which stays the first one", function()
      show(write("deep/er/a.md"))
      write("b.md")
      local files = ask("files")
      assert.are.same({ "b.md", "deep/er/a.md" }, files.list)
      assert.are.same({
        cwd = label(dir),
        doc = label(vim.fs.joinpath(dir, "deep/er")),
        cwdListed = true,
        docListed = false,
        same = false,
      }, files.places)
    end)

    it("is listed on request, and its files can be opened, no others", function()
      local a = write("deep/er/a.md")
      write("deep/er/sub/c.md")
      write("b.md")
      show(a)
      ask("files")
      local files = ask("files:doc")
      assert.are.same({ "a.md", "sub/c.md" }, files.list)
      assert.is_true(files.places.docListed)
      assert.is_false(files.places.cwdListed)
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:b.md")
      assert.are.equal("Not opened: b.md: not in the list Neovim sent", notes[1])
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "open:a.md")
      assert.is_true(same_file(vim.api.nvim_buf_get_name(0), a))
      assert.is_true(ask("files").places.cwdListed)
    end)

    it("is that of the room's document, not of the buffer in front", function()
      show(write("deep/a.md"))
      vim.cmd.edit(vim.fn.fnameescape(write("other/b.md")))
      assert.are.same({ "a.md" }, ask("files:doc").list)
    end)

    it("is not taken from the page", function()
      show(write("deep/a.md"))
      write("other/b.md")
      local n = #sent
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:doc:other")
      assert.are.equal(n, #sent)
    end)

    it("can be the cwd, which both say", function()
      show(write("a.md"))
      local places = ask("files").places
      assert.is_true(places.same and places.cwdListed and places.docListed)
    end)

    it("is missing with a reason, and then lists nothing", function()
      write("a.md")
      local places = ask("files").places
      assert.is_false(places.doc)
      assert.is_false(places.docListed)
      assert.is_false(places.same)
      assert.are.equal("No document is open", places.why)
      local n = #sent
      tab_bar.handle(ROOM, tab_bar.PREFIX .. "files:doc")
      assert.are.equal(n, #sent)
      assert.are.equal("Not listed: No document is open", notes[1])

      show(vim.fs.joinpath(dir, "gone/new.md"))
      assert.are.equal("Its folder does not exist", ask("files").places.why)

      local generated = require("mdview.core.generated")
      local by_name = generated.by_name
      generated.by_name = function()
        return 1
      end
      places = ask("files").places
      generated.by_name = by_name
      assert.are.equal("The document is no file", places.why)
    end)

    it("is said again when the room shows another document or none, once", function()
      local a, b = write("one/a.md"), write("two/b.md")
      show(a)
      ask("files:doc")
      local n = #sent
      show(b)
      assert.are.equal(n + 1, #sent)
      assert.are.equal(ROOM, sent[#sent].room)
      assert.are.equal(label(vim.fs.joinpath(dir, "two")), sent[#sent].filePlaces.doc)
      assert.is_false(sent[#sent].filePlaces.docListed)
      show(vim.fs.joinpath(dir, "two/c.md"))
      assert.are.equal(n + 1, #sent)
      live.forget_room(ROOM)
      assert.are.equal("No document is open", sent[#sent].filePlaces.why)
    end)

    it("is said again when the cwd changed", function()
      show(write("one/a.md"))
      ask("files")
      vim.cmd.cd("one")
      picker.refresh()
      local places = sent[#sent].filePlaces
      assert.are.equal(label(vim.fs.joinpath(dir, "one")), places.cwd)
      assert.is_true(places.same)
      assert.is_false(places.cwdListed)
      assert.is_true(vim.tbl_contains(tab_bar.EVENTS, "DirChanged"))
    end)

    it("is not said to a room that never asked for a list", function()
      show(write("one/a.md"))
      assert.are.same({}, sent)
    end)
  end)

  it("names the case folder with the group bar's lists", function()
    bcfg.defaults.group_bar = true
    bcfg.defaults.case_dir = "~/Cases"
    assert.are.equal("~/Cases", tab_bar.fields().caseDir)
    -- what the icon opens, not the raw setting, `/`-separated
    local want = (vim.fn.fnamemodify(vim.fs.joinpath(dir, "Cases"), ":~"):gsub("\\", "/"))
    vim.env.MDVIEW_SPEC_CASES = vim.fs.joinpath(dir, "Cases")
    bcfg.defaults.case_dir = "$MDVIEW_SPEC_CASES"
    local label = tab_bar.fields().caseDir
    vim.env.MDVIEW_SPEC_CASES = nil
    assert.are.equal(want, label)
    bcfg.defaults.case_dir = "Cases"
    assert.are.equal(want, tab_bar.fields().caseDir)
    bcfg.defaults.case_dir = nil
    assert.is_false(tab_bar.fields().caseDir)
    bcfg.defaults.case_dir = "~/Cases"
    bcfg.defaults.group_bar = false
    assert.is_false(tab_bar.fields().caseDir)
  end)
end)
