---@module 'tests.nvim.bar_actions_spec'
-- The entries of the right-click menu in the preview's bars (core/bar_actions).

---@diagnostic disable: undefined-global, duplicate-set-field

local actions = require("mdview.core.bar_actions")
local tab_bar = require("mdview.core.tab_bar")
local control = require("mdview.adapter.control")
local state = require("mdview.core.state")
local bcfg = require("mdview.config.browser")

local ROOM = "room.md"

describe("the menu of the bars", function()
  local saved, notes, dir, bufs_before

  local function file(name, text)
    local path = dir .. "/" .. name
    vim.fn.writefile({ text or name }, path)
    local buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    vim.bo[buf].buflisted = true
    return buf
  end

  local function run(action, buf, rest)
    tab_bar.handle(ROOM, ("mdview-tab:do:%s:%d:0%s"):format(action, buf, rest and (":" .. rest) or ""))
  end

  before_each(function()
    saved = {
      send = control.send,
      broadcast = control.broadcast,
      get_server = state.get_server,
      buffer_bar = bcfg.defaults.buffer_bar,
      clipboard = vim.fn.getreg('"'),
    }
    notes = {}
    control.send = function(fields)
      if fields.notice then
        notes[#notes + 1] = fields.notice
      end
      return true
    end
    control.broadcast = function()
      return true
    end
    state.get_server = function()
      return {}
    end
    bcfg.defaults.buffer_bar = true
    tab_bar._reset()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    bufs_before = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      bufs_before[b] = true
    end
  end)

  after_each(function()
    control.send, control.broadcast = saved.send, saved.broadcast
    state.get_server = saved.get_server
    bcfg.defaults.buffer_bar = saved.buffer_bar
    vim.fn.setreg('"', saved.clipboard)
    -- Show a buffer that stays, so that deleting the others makes no new one.
    for b in pairs(bufs_before) do
      if vim.api.nvim_buf_is_valid(b) then
        vim.api.nvim_win_set_buf(0, b)
        break
      end
    end
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not bufs_before[b] then
        pcall(vim.api.nvim_buf_delete, b, { force = true })
      end
    end
    vim.fn.delete(dir, "rf")
  end)

  it("copies the absolute path and the file name", function()
    local a = file("a.md")
    run("copy-abs", a)
    assert.are.equal(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(a), ":p"), vim.fn.getreg('"'))
    run("copy-name", a)
    assert.are.equal("a.md", vim.fn.getreg('"'))
  end)

  it("renames the file and the buffer", function()
    local a = file("a.md", "text")
    run("rename", a, "new%20name.md")
    assert.are.equal(1, vim.fn.filereadable(dir .. "/new name.md"))
    assert.are.equal(0, vim.fn.filereadable(dir .. "/a.md"))
    assert.are.equal("new name.md", vim.fn.fnamemodify(vim.api.nvim_buf_get_name(a), ":t"))
    assert.is_false(vim.bo[a].modified)
  end)

  it("renames a file to another case of its own name", function()
    local a = file("a.md", "text")
    run("rename", a, "A.md")
    assert.are.equal("A.md", vim.fn.fnamemodify(vim.api.nvim_buf_get_name(a), ":t"))
    assert.are.equal("text", vim.fn.readfile(dir .. "/A.md")[1])
  end)

  it("ignores a buffer number that is none", function()
    assert.has_no.errors(function()
      run("copy-abs", 999999999999999)
    end)
    assert.are.equal(0, #notes)
  end)

  it("renames neither over a file nor out of the folder nor with changes", function()
    local b = file("b.md", "b")
    local a = file("a.md", "a")
    run("rename", a, "b.md")
    run("rename", a, "..%2Fup.md")
    run("rename", a, "..")
    assert.are.equal("a", vim.fn.readfile(dir .. "/a.md")[1])
    assert.are.equal("b", vim.fn.readfile(dir .. "/b.md")[1])
    assert.are.equal(3, #notes)
    vim.api.nvim_buf_set_lines(a, 0, -1, false, { "changed" })
    run("rename", a, "c.md")
    assert.are.equal(1, vim.fn.filereadable(dir .. "/a.md"))
    assert.is_true(vim.api.nvim_buf_is_valid(b))
  end)

  it("closes the others and keeps what has unsaved changes", function()
    local a, b, c = file("a.md"), file("b.md"), file("c.md")
    vim.api.nvim_buf_set_lines(c, 0, -1, false, { "changed" })
    run("close-others", a)
    assert.is_true(vim.bo[a].buflisted)
    assert.is_false(vim.api.nvim_buf_is_valid(b) and vim.bo[b].buflisted)
    assert.is_true(vim.bo[c].buflisted)
    assert.is_truthy(notes[#notes]:find("unsaved changes kept", 1, true))
  end)

  it("picks what lies left, right or saved", function()
    local a, b, c = file("a.md"), file("b.md"), file("c.md")
    local row = { a, b, c }
    assert.are.same({ a }, actions.to_close("close-left", row, b))
    assert.are.same({ c }, actions.to_close("close-right", row, b))
    vim.api.nvim_buf_set_lines(c, 0, -1, false, { "changed" })
    assert.are.same({ a }, actions.to_close("close-saved", row, b))
    assert.are.same({}, actions.to_close("close-others", row, 0))
  end)

  it("sorts the row by name", function()
    local c, a, b = file("c.md"), file("a.md"), file("b.md")
    run("sort-name", c)
    local order = {}
    for _, entry in ipairs(tab_bar.buffer_list()) do
      if entry.id == a or entry.id == b or entry.id == c then
        order[#order + 1] = entry.id
      end
    end
    assert.are.same({ a, b, c }, order)
  end)

  it("saves the buffer", function()
    local a = file("a.md", "old")
    vim.api.nvim_buf_set_lines(a, 0, -1, false, { "new" })
    run("save", a)
    assert.are.equal("new", vim.fn.readfile(dir .. "/a.md")[1])
  end)
end)
