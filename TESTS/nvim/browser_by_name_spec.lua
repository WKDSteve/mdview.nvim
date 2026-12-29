---@module 'tests.nvim.browser_by_name_spec'
-- `browser.browser` names a browser: that one is started or none, wherever it is installed. On Windows a browser is
-- hardly ever on the PATH, so the name leads to its install folder; and a file of the current folder that is called
-- like a browser is no browser. No browser is started or needs to be there: the install folders are stand-ins.

---@diagnostic disable: undefined-global, duplicate-set-field

local bcfg = require("mdview.config.browser")
local probe = require("mdview.adapter.browser.probe_platform_paths")
local resolve_command = require("mdview.adapter.browser.resolve_command")

local windows = vim.fn.has("win32") == 1

describe("a browser by its name", function()
  local dir, saved, cwd

  before_each(function()
    saved = {
      browser = bcfg.defaults.browser,
      cmd = bcfg.defaults.browser_cmd,
      open_mode = bcfg.defaults.open_mode,
      path = vim.env.PATH,
      no_cwd = vim.env.NoDefaultCurrentDirectoryInExePath,
      shell = vim.o.shell,
      getenv = os.getenv,
    }
    dir = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(dir, "p")
    cwd = vim.fn.getcwd()
    if windows then
      -- Without these two Neovim never looks into the current folder.
      vim.env.NoDefaultCurrentDirectoryInExePath = nil
      vim.o.shell = "cmd.exe"
    end
    vim.env.PATH = dir .. "/empty"
    -- luacheck: push ignore 122
    os.getenv = function(name)
      if name:find("^PROGRAMFILES") or name == "LOCALAPPDATA" then
        return name == "PROGRAMFILES" and dir or nil
      end
      return saved.getenv(name)
    end
    -- luacheck: pop
    bcfg.defaults.browser_cmd = ""
  end)

  after_each(function()
    -- luacheck: push ignore 122
    os.getenv = saved.getenv
    -- luacheck: pop
    vim.fn.chdir(cwd)
    vim.env.PATH, vim.env.NoDefaultCurrentDirectoryInExePath = saved.path, saved.no_cwd
    vim.o.shell = saved.shell
    bcfg.defaults.browser, bcfg.defaults.browser_cmd = saved.browser, saved.cmd
    bcfg.defaults.open_mode = "default"
    bcfg.resolve_with_notify(false) -- forgets what was resolved
    bcfg.defaults.open_mode = saved.open_mode
    vim.fn.delete(dir, "rf")
  end)

  ---@param rel string
  local function install(rel)
    vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. rel), "p")
    vim.fn.writefile({ "no program" }, dir .. "/" .. rel)
  end

  ---@param name string
  ---@return string|nil file name of what was found
  ---@return string|nil err
  local function resolve(name)
    bcfg.defaults.browser = name
    local err = bcfg.resolve_browser_cmd()
    local cmd = bcfg.get_resolved_cmd()
    return cmd and vim.fs.basename(cmd), err
  end

  it("is that browser, not the first one that is installed", function()
    if not windows then
      print("n/a  the install folders can only be moved on Windows")
      return
    end
    install("Google/Chrome/Application/chrome.exe")
    install("Microsoft/Edge/Application/msedge.exe")
    assert.are.equal("chrome.exe", (resolve("chrome")))
    assert.are.equal("msedge.exe", (resolve("msedge")))
    assert.are.equal("msedge.exe", (resolve("Edge")))
    local cmd, err = resolve("firefox")
    assert.is_nil(cmd)
    assert.is_truthy(err and err:find("'firefox' could not be resolved", 1, true), err)
    install("Mozilla Firefox/firefox.exe")
    assert.are.equal("firefox.exe", (resolve("firefox")))
  end)

  it("has no install folders of another browser", function()
    assert.is_true(#probe("chrome") > 0)
    for _, path in ipairs(probe("firefox")) do
      assert.is_truthy(path:lower():find("firefox", 1, true), path)
    end
    assert.are.same(probe("msedge"), probe("microsoft-edge"))
    assert.are.same({}, probe("no-such-browser"))
  end)

  it("is not a file of the current folder", function()
    if windows then
      install("Google/Chrome/Application/chrome.exe")
    end
    vim.fn.mkdir(dir .. "/project", "p")
    vim.fn.chdir(dir .. "/project")
    for _, name in ipairs({ "chrome.exe", "chrome", "firefox" }) do
      vim.fn.writefile({ "no program" }, name)
    end
    if windows then
      assert.are.equal(1, vim.fn.executable("chrome"), "executable() finds the planted file: the case shows something")
    end
    local cmd = resolve("chrome")
    assert.is_true(cmd ~= "chrome", "the planted file was taken")
    if windows then
      assert.are.equal("chrome.exe", cmd)
      assert.is_truthy(bcfg.get_resolved_cmd():find("Google", 1, true), bcfg.get_resolved_cmd())
    end
    local command, err = resolve_command("firefox", nil)
    assert.is_nil(command)
    assert.is_truthy(err:find("not usable", 1, true), err)
  end)
end)
