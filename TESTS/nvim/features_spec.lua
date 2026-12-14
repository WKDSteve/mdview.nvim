---@module 'tests.nvim.features_spec'
-- Every feature names the release it came with: an older pinned relay or client
-- is reported instead of the feature doing nothing, and the table in
-- docs/installation.md says the same.

---@diagnostic disable: undefined-global, duplicate-set-field

local features = require("mdview.core.features")
local server_args = require("mdview.adapter.server_args")
local config = require("mdview.config")
local bcfg = require("mdview.config.browser")

local this = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(this)))

local function sources(binary, web)
  return { binary = { path = "b", source = binary }, web_root = { path = "w", source = web } }
end

local function ids(list)
  local out = {}
  for _, f in ipairs(list) do
    out[f.id] = true
  end
  return out
end

describe("features and the release they need", function()
  local version, click, group, msgs, notify

  before_each(function()
    version = config.defaults.install.version
    click = bcfg.defaults.click_sets_cursor
    group = bcfg.defaults.group_bar
    msgs, notify = {}, vim.notify
    vim.notify = function(msg)
      msgs[#msgs + 1] = msg
    end
    features._reset_warned()
  end)

  after_each(function()
    config.defaults.install.version = version
    bcfg.defaults.click_sets_cursor = click
    bcfg.defaults.group_bar = group
    vim.notify = notify
  end)

  it("lists what a release lacks, by the part that comes from it", function()
    config.defaults.install.version = "v0.4.6"
    local both = ids(features.missing(sources("release", "release")))
    assert.is_true(both.source and both.click_cursor and both.events)
    assert.is_nil(both.edit)
    local relay_only = ids(features.missing(sources("release", "local")))
    assert.is_nil(relay_only.source)
    assert.is_true(relay_only.events)
    assert.are.same({}, features.missing(sources("local", "dev")))
  end)

  it("does not guess about a version it cannot compare", function()
    config.defaults.install.version = "nightly"
    assert.are.same({}, features.missing(sources("release", "release")))
    assert.is_true(features.older("v0.4.9", "v0.4.10"))
    assert.is_false(features.older("v0.5.0", "v0.4.7"))
  end)

  it("warns once at the start about what the configuration turns on", function()
    config.defaults.install.version = "v0.4.6"
    bcfg.defaults.click_sets_cursor = true
    -- On by default, and newer than v0.4.6 too: one feature at a time here.
    bcfg.defaults.group_bar = false
    features.warn_configured(sources("release", "release"))
    features.warn_configured(sources("release", "release"))
    assert.are.equal(1, #msgs)
    assert.is_truthy(msgs[1]:find("clickcursor", 1, true))
    assert.is_truthy(msgs[1]:find("v0.4.7", 1, true))
  end)

  it("a command names the missing release", function()
    local real = server_args.sources
    server_args.sources = function()
      return sources("release", "release")
    end
    config.defaults.install.version = "v0.4.6"
    require("mdview.bindings.usrcmds.clickcursor").run("on")
    server_args.sources = real
    assert.is_truthy(table.concat(msgs, "\n"):find("needs release v0.4.7", 1, true))
  end)

  it("the docs table says the same", function()
    local doc = table.concat(vim.fn.readfile(root .. "/docs/installation.md"), "\n")
    for _, f in ipairs(features.list) do
      assert.is_truthy(doc:find(("| %s | %s |"):format(f.label, f.since), 1, true), f.id)
    end
  end)

  it("reports a local relay older than its sources", function()
    local tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp .. "/native/server", "p")
    local bin = tmp .. "/native/server/mdview-server"
    vim.fn.writefile({ "x" }, bin)
    vim.fn.writefile({ "package main" }, tmp .. "/native/server/main.go")
    local uv = vim.uv or vim.loop
    assert(uv.fs_utime(bin, 1000000, 1000000))
    server_args._root = tmp
    local msg = server_args.mismatch({ path = bin, source = "local" }, { path = "w", source = "dev" })
    server_args._root = nil
    vim.fn.delete(tmp, "rf")
    assert.is_truthy(msg and msg:find("npm run build:go", 1, true))
  end)
end)
