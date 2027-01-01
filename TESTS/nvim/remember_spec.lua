---@module 'tests.nvim.remember_spec'
-- What the page changed: kept for the next start, except where setup() says
-- something itself (core/remember, core/settings).

---@diagnostic disable: undefined-global, duplicate-set-field

local settings = require("mdview.core.settings")
local remember = require("mdview.core.remember")
local config = require("mdview.config")
local control = require("mdview.adapter.control")

describe("core/remember", function()
  local orig, file

  before_each(function()
    orig = { notify = vim.notify, send = control.send, broadcast = control.broadcast, path = remember.path }
    file = vim.fn.tempname() .. "/mdview/settings.json"
    remember.path = function()
      return file
    end
    vim.notify = function() end
    control.send = function()
      return true
    end
    control.broadcast = control.send
    config.merge({ browser = { images = "collapsed" } })
  end)

  after_each(function()
    settings.reset()
    config.merge(nil)
    vim.notify, control.send, control.broadcast = orig.notify, orig.send, orig.broadcast
    remember.path = orig.path
    vim.fn.delete(vim.fs.dirname(vim.fs.dirname(file)), "rf")
  end)

  local function set(text)
    settings.handle("room", "mdview-set:" .. text)
  end

  --- A new Neovim: setup() again, then :MDView start.
  local function again(opts)
    settings.reset()
    config.merge(opts or { browser = { images = "collapsed" } })
    settings.restore()
  end

  it("keeps what setup() does not name", function()
    set("browser.preserve_blank_lines=true")
    set("browser.controls=true")
    set("scheme=dark")
    again()
    assert.is_true(config.defaults.browser.preserve_blank_lines)
    assert.is_true(config.defaults.browser.controls)
    assert.are.equal("github-dark", config.defaults.browser.theme)
  end)

  it("lets setup() win at the next start, and when the session ends", function()
    set("browser.images=off")
    assert.are.equal("off", config.defaults.browser.images)
    assert.are.same({}, remember.read())
    settings.reset()
    assert.are.equal("collapsed", config.defaults.browser.images)

    set("browser.zoom=1.5")
    again({ browser = { zoom = 2 } })
    assert.are.equal(2, config.defaults.browser.zoom)
  end)

  it("leaves a value a command set after the page", function()
    set("browser.images=off")
    config.defaults.browser.images = "inline"
    settings.reset()
    assert.are.equal("inline", config.defaults.browser.images)
  end)

  it("forgets on a reset, and removes the file with the last value", function()
    set("browser.preserve_blank_lines=true")
    assert.are.equal(1, vim.fn.filereadable(file))
    set("reset:browser.preserve_blank_lines")
    assert.are.equal(0, vim.fn.filereadable(file))
    again()
    assert.is_false(config.defaults.browser.preserve_blank_lines)
  end)

  it("widens the preview to every file again", function()
    set("any_file=true")
    again()
    assert.is_true(config.defaults.any_file)
    assert.are.same({ "*" }, config.defaults.ft_pattern)
  end)

  it("never keeps what shows typed keys, sends text out or writes a log", function()
    set("browser.overlays.keycast=true")
    set("browser.display_lang=fr")
    assert.are.same({}, remember.read())
  end)

  it("takes nothing from the file the page could not set", function()
    vim.fn.mkdir(vim.fs.dirname(file), "p")
    vim.fn.writefile({
      vim.json.encode({
        ["browser.browser_cmd"] = "evil",
        ["browser.open_url"] = "https://example.com",
        ["browser.zoom"] = 99,
        ["browser.theme"] = "../x",
        ["browser.display_lang"] = "fr",
        edit_blocks = "yes",
      }),
    }, file)
    local before = vim.deepcopy(config.defaults)
    settings.restore()
    assert.are.same(before, config.defaults)
    vim.fn.writefile({ "{broken" }, file)
    settings.restore()
    assert.are.same(before, config.defaults)
  end)

  it("does not override what a command set before the start", function()
    set("browser.zoom=1.5")
    settings.reset()
    config.merge(nil)
    config.defaults.browser.zoom = 0.8
    settings.restore()
    assert.are.equal(0.8, config.defaults.browser.zoom)
  end)
end)
