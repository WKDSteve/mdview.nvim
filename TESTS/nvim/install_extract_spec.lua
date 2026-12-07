---@module 'tests.nvim.install_extract_spec'
-- Unpacking the client bundle must work with whatever `tar` is first on PATH. Git for Windows puts GNU tar
-- there, which reads the colon of "C:/..." as a remote host; the case makes that the first one.

---@diagnostic disable: undefined-global

local install = require("mdview.adapter.install")
local config = require("mdview.config")
local fn = vim.fn

local orig_version = config.defaults.install.version
local orig_path = vim.env.PATH
local version = "v0.0.0-mdview-extract-spec-" .. tostring((vim.uv or vim.loop).hrtime())
local dir = fn.stdpath("data") .. "/mdview/bin/" .. version

describe("client bundle extraction", function()
  before_each(function()
    config.defaults.install.version = version
  end)

  after_each(function()
    config.defaults.install.version = orig_version
    vim.env.PATH = orig_path
    fn.delete(dir, "rf")
  end)

  it("unpacks the archive, also with GNU tar first on PATH", function()
    fn.mkdir(dir .. "/src", "p")
    fn.writefile({ "<html></html>" }, dir .. "/src/index.html")
    local job = fn.jobstart({ "tar", "-czf", "mdview-client.tar.gz", "-C", "src", "index.html" }, { cwd = dir })
    assert.are.equal(0, fn.jobwait({ job }, 20000)[1])

    local gnu = (vim.env.ProgramFiles or "C:/Program Files") .. "/Git/usr/bin"
    if fn.has("win32") == 1 and fn.executable(gnu .. "/tar.exe") == 1 then
      vim.env.PATH = gnu .. ";" .. orig_path
    end

    local web_root, err = install.ensure_client_bundle()
    assert.is_nil(err)
    assert.are.equal(1, fn.filereadable(web_root .. "/index.html"))
  end)
end)
