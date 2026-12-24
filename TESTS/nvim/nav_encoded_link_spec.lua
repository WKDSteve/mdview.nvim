---@module 'tests.nvim.nav_encoded_link_spec'
-- A click on a link to a file with a space or an umlaut in its name: the renderer percent-encodes a link's target, so
-- the relay hands Neovim "my%20file.md". It opens "my file.md" and does not say that the file is not there.

---@diagnostic disable: undefined-global, duplicate-set-field

local inbound = require("mdview.adapter.inbound_poll")
local normalize = require("mdview.helper.normalize")

describe("a clicked link whose target is percent-encoded", function()
  local dir, main, home

  before_each(function()
    home = vim.api.nvim_get_current_buf()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    dir = vim.uv.fs_realpath(dir) or dir
    for _, name in ipairs({ "main.md", "my file.md", "\195\188ber.md", "a%20b.md", "both here.md", "both%20here.md" }) do
      vim.fn.writefile({ "# " .. name }, dir .. "/" .. name)
    end
    main = assert(normalize.path(dir .. "/main.md"))
    local buf = vim.fn.bufadd(main)
    vim.fn.bufload(buf)
    vim.api.nvim_set_current_buf(buf)
  end)

  after_each(function()
    vim.api.nvim_set_current_buf(home)
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if b ~= home then
        vim.api.nvim_buf_delete(b, { force = true })
      end
    end
    vim.fn.delete(dir, "rf")
  end)

  ---@param href string
  ---@return string # the first line of the buffer the click leaves in the window
  local function click(href)
    inbound._handle_nav(main, href)
    return vim.api.nvim_buf_get_lines(0, 0, 1, false)[1]
  end

  it("opens the file with a space in its name", function()
    assert.are.equal("# my file.md", click("my%20file.md"))
  end)

  it("opens the file with an umlaut in its name", function()
    assert.are.equal("# \195\188ber.md", click("%C3%BCber.md"))
  end)

  it("still opens a file whose name holds the escape itself, but prefers the decoded name", function()
    assert.are.equal("# a%20b.md", click("a%20b.md"))
    vim.api.nvim_set_current_buf(vim.fn.bufadd(main))
    assert.are.equal("# both here.md", click("both%20here.md"))
  end)

  it("does not take an encoded slash for an absolute path", function()
    local asked = dir .. "/my%20file.md"
    assert.are.equal("# main.md", click((asked:gsub("/", "%%2F"))))
  end)
end)
