---@diagnostic disable: undefined-global, undefined-field, duplicate-set-field
-- TESTS/nvim/open_literal_spec.lua -- a file is opened by its real name, whatever characters the name holds.

local windows = vim.fn.has("win32") == 1
---@type string[]
local names = {
  "plain.md",
  "with space.md",
  "ümläut.md",
  "$LITERAL_NAME.md",
  "`mkdir marker`.md",
  "+x.md",
  "50%.md",
  "#1.md",
  "[1].md",
}
if not windows then
  table.insert(names, "line\nbreak.md") -- no file can have this name on Windows
end

local work, cwd, tab, before

---@param rel string
---@return string
local function put(rel)
  local path = work .. "/" .. rel
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb"))
  f:write("one\ntwo\nthree\n")
  f:close()
  return path
end

---The name of the buffer in the current window.
---@return string
local function shown()
  return vim.fs.normalize(vim.api.nvim_buf_get_name(0), { expand_env = false })
end

---Whether a name was read as syntax: that makes this folder.
---@return boolean
local function marked()
  return vim.uv.fs_stat(work .. "/marker") ~= nil
end

---An empty buffer of its own in the current window: `:edit` reuses it, never the one the editor started with.
local function blank()
  vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(true, false))
end

local function begin()
  cwd = vim.fn.getcwd()
  work = vim.fn.tempname()
  vim.fn.mkdir(work, "p")
  work = vim.fs.normalize(assert(vim.uv.fs_realpath(work)), { expand_env = false })
  vim.api.nvim_set_current_dir(work)
  vim.env.LITERAL_NAME = "expanded"
  tab, before = vim.api.nvim_get_current_tabpage(), {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    before[buf] = true
  end
  vim.cmd("tab split")
  blank()
end

local function finish()
  if vim.api.nvim_tabpage_is_valid(tab) then
    vim.api.nvim_set_current_tabpage(tab)
  end
  vim.cmd("silent! tabonly!")
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if not before[buf] then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
  vim.env.LITERAL_NAME = nil
  vim.api.nvim_set_current_dir(cwd)
  vim.fn.delete(work, "rf")
end

describe("files are opened by their real names", function()
  before_each(begin)
  after_each(finish)

  it("a link clicked in the browser", function()
    local inbound = require("mdview.adapter.inbound_poll")
    for _, name in ipairs(names) do
      local path = put("nav/" .. name)
      blank()
      inbound._handle_nav(work .. "/nav/index.md", name)
      assert.are.equal(path, shown())
      blank()
      inbound._handle_nav(work .. "/nav/index.md", path)
      assert.are.equal(path, shown())
      assert.is_false(marked(), name)
    end
  end)

  it("the diagnostics report", function()
    local diagnose = require("mdview.bindings.usrcmds.diagnose")
    for _, name in ipairs(names) do
      diagnose.run(work .. "/" .. name)
      assert.are.equal(work .. "/" .. name, shown())
      vim.cmd("tabclose")
      assert.is_false(marked(), name)
    end
  end)

  it("a typed path of the diagnostics report is resolved once", function()
    local had = vim.fn.exists(":MDView") == 2
    if not had then
      require("mdview.bindings.usrcmds").attach()
    end
    local home = vim.env.HOME
    vim.env.HOME, vim.env.LITERAL_DIR = work, work .. "/$LITERAL_NAME"
    vim.fn.mkdir(vim.env.LITERAL_DIR, "p")
    vim.cmd([[MDView diagnose $LITERAL_DIR/typed.md]])
    local by_variable = shown()
    vim.cmd("tabclose")
    local by_home
    if not windows then -- the home folder is no matter of $HOME there
      vim.cmd("MDView diagnose ~/typed.md")
      by_home = shown()
      vim.cmd("tabclose")
    end
    vim.env.HOME, vim.env.LITERAL_DIR = home, nil
    if not had then
      vim.api.nvim_del_user_command("MDView")
    end
    assert.are.equal(work .. "/$LITERAL_NAME/typed.md", by_variable)
    if not windows then
      assert.are.equal(work .. "/typed.md", by_home)
    end
  end)

  it("a pick of the file explorer, in the window, a split, a tab and the background", function()
    local picker = require("mdview.core.file_picker")
    local control = require("mdview.adapter.control")
    local send, resolve = control.send, picker.resolve
    local notes = {}
    control.send = function(fields)
      notes[#notes + 1] = fields.notice
      return true
    end
    local ok, err = pcall(function()
      for _, name in ipairs(names) do
        local path = put("pick/" .. name)
        picker.resolve = function()
          return path
        end
        for _, where in ipairs({ "", ":buffer", ":split", ":tab" }) do
          blank()
          picker.open("room.md", "x" .. where)
          assert.are.same({}, notes)
          assert.are.equal(path, shown())
          vim.cmd("silent! only")
          blank()
        end
        vim.api.nvim_buf_delete(vim.fn.bufadd(path), { force = true })
        picker.open("room.md", "x:bg")
        assert.are.same({}, notes)
        assert.are.equal(1, vim.fn.bufexists(path))
        assert.is_true(vim.bo[vim.fn.bufadd(path)].buflisted)
        assert.is_false(marked(), name)
      end
    end)
    control.send, picker.resolve = send, resolve
    assert(ok, err)
  end)

  it("a link of a generated view", function()
    local views = require("mdview.core.views")
    for _, name in ipairs(names) do
      local path = put("view/" .. name)
      blank()
      views._clicked({
        open_target = function()
          return path, 2
        end,
      }, { buf = nil }, "x")
      assert.are.equal(path, shown())
      assert.are.equal(2, vim.api.nvim_win_get_cursor(0)[1])
      vim.cmd("silent! only")
      assert.is_false(marked(), name)
    end
  end)
end)
