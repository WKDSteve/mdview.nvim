---@module 'tests.nvim.settings_spec'
-- What the page may switch in Neovim (core/settings): the list covers every
-- option and every :MDView command, takes only what it names, and says back
-- what holds.

---@diagnostic disable: undefined-global, duplicate-set-field

local settings = require("mdview.core.settings")
local config = require("mdview.config")
local control = require("mdview.adapter.control")
local features = require("mdview.core.features")
local poll = require("mdview.adapter.inbound_poll")
local state = require("mdview.core.state")
local DEFAULTS = require("mdview.config.DEFAULTS")

--- Every option of DEFAULTS.lua as a dotted path, and the ones whose default is nil.
---@return table<string, true>
local function options()
  local out = {}
  local function walk(tbl, prefix)
    for key, value in pairs(tbl) do
      local path = prefix .. key
      -- A table with names in it is a group; one without is a value, or an
      -- empty group whose keys the lists name (standalone).
      if type(value) == "table" and not vim.islist(value) then
        walk(value, path .. ".")
      elseif not (type(value) == "table" and next(value) == nil and settings.LOCKED[path] == nil) then
        out[path] = true
      end
    end
  end
  walk(DEFAULTS, "")
  return out
end

--- :MDView commands the page does not offer, each with the reason.
local NOT_OFFERED = {
  start = "there is no page before it",
  toggle = "start and stop",
  standalone = "a preview of its own, without this Neovim",
  ["preview-tab"] = "a preview inside Neovim",
  ["file-log path"] = "a path",
  ["overlay"] = "only lists them",
}

describe("core/settings", function()
  local sent, messages, orig

  before_each(function()
    orig = { notify = vim.notify, send = control.send, broadcast = control.broadcast, check = features.check }
    sent, messages = {}, {}
    vim.notify = function(msg)
      messages[#messages + 1] = msg
    end
    control.send = function(fields, room)
      sent[#sent + 1] = { fields = fields, room = room }
      return true
    end
    control.broadcast = control.send
    features.check = function()
      return true
    end
    config.merge({})
    settings.reset()
    state.set_server({ stub = true })
  end)

  after_each(function()
    vim.notify, control.send, control.broadcast, features.check = orig.notify, orig.send, orig.broadcast, orig.check
    settings.reset()
    state.set_server(nil)
    config.merge({})
    require("mdview.bindings.autocmds.auto_reload").stop()
    pcall(vim.api.nvim_del_user_command, "MDView")
  end)

  ---@param id string
  ---@return table
  local function shown(id)
    for _, item in ipairs(settings.state().items) do
      if item.id == id then
        return item
      end
    end
    error("no setting " .. id)
  end

  ---@return table[]
  local function lists()
    return vim.tbl_filter(function(s)
      return s.fields.settings ~= nil
    end, sent)
  end

  ---@return string
  local function notices()
    local out = {}
    for _, s in ipairs(sent) do
      out[#out + 1] = s.fields.notice
    end
    return table.concat(out, "\n")
  end

  it("has every option in one of its lists, and none that does not exist", function()
    local offered = {}
    for _, item in ipairs(settings.SETTINGS) do
      offered[item.path or item.id] = item.get == nil or item.id == "file_log" or nil
    end
    local known = options()
    for path in pairs(known) do
      assert.is_true((offered[path] ~= nil) ~= (settings.LOCKED[path] ~= nil), path .. " is in exactly one list")
    end
    -- The default of these is nil, so DEFAULTS.lua does not name them.
    for path in pairs(vim.tbl_extend("error", offered, settings.LOCKED)) do
      if not known[path] then
        assert.is_nil(vim.tbl_get(DEFAULTS, unpack(vim.split(path, ".", { plain = true }))), path)
      end
    end
  end)

  it("covers every :MDView command, or says why not", function()
    local covered = vim.deepcopy(NOT_OFFERED)
    for _, list in ipairs({ settings.SETTINGS, settings.ACTIONS }) do
      for _, entry in ipairs(list) do
        if entry.command then
          covered[entry.command] = true
        end
      end
    end
    require("mdview.bindings.usrcmds").attach()
    local routes = require("lib.nvim.bindings.usercmd.composer").registry().MDView:spec().routes
    local seen = {}
    for _, route in ipairs(routes) do
      local path = table.concat(route.path, " ")
      seen[path], seen[route.path[1]] = true, true
      assert.is_truthy(covered[path] or covered[route.path[1]], ":MDView " .. path .. " is neither offered nor excused")
    end
    for name in pairs(covered) do
      assert.is_truthy(seen[name] or seen[vim.split(name, " ")[1]], ":MDView " .. name .. " does not exist")
    end
  end)

  it("gives every setting a value of its kind, and one a choice takes", function()
    local types = { switch = "boolean", choice = "string", number = "number", text = "string" }
    local ids = {}
    for _, item in ipairs(settings.state().items) do
      assert.is_nil(ids[item.id], item.id .. " is there once")
      ids[item.id] = true
      assert.are.equal(types[item.kind], type(item.value), item.id)
      if item.kind == "choice" then
        assert.is_true(vim.tbl_contains(item.values, item.value), item.id)
      end
      assert.is_false(item.changed or false, item.id .. " is as setup() left it")
    end
    assert.is_truthy(vim.json.encode(settings.state()))
  end)

  it("changes a setting the way its command does, and sends the list", function()
    settings.handle("room", "mdview-set:list")
    settings.handle("room", "mdview-set:browser.zoom=1.5")
    assert.are.equal(1.5, config.defaults.browser.zoom)
    assert.is_truthy(table.concat(messages, "\n"):find("preview zoom: 150%%"))
    local last = lists()[#lists()]
    assert.are.equal("room", last.room)
    assert.is_true(shown("browser.zoom").changed)
    assert.are.equal("", notices())
  end)

  it("switches every switch on and off again", function()
    local skip = {
      -- Need a plugin, a document or a file that a bare Neovim does not have.
      ["browser.overlays.keycast"] = true,
      pin = true,
      file_log = true,
    }
    for _, item in ipairs(settings.SETTINGS) do
      if item.kind == "switch" and not skip[item.id] then
        local before = shown(item.id).value
        for _, value in ipairs({ not before, before }) do
          settings.handle("room", ("mdview-set:%s=%s"):format(item.id, tostring(value)))
          assert.are.equal(value, shown(item.id).value, item.id)
        end
      end
    end
    assert.are.equal("", notices())
  end)

  it("takes every value a choice lists", function()
    for _, item in ipairs(settings.state().items) do
      if item.kind == "choice" and item.id ~= "browser.theme" then
        for _, value in ipairs(item.values) do
          settings.handle("room", ("mdview-set:%s=%s"):format(item.id, value))
          -- A Neovim colorscheme has no light or dark of its own here; the default theme has.
          assert.are.equal(value, shown(item.id).value, item.id)
        end
      end
    end
  end)

  it("refuses what it does not name, and changes nothing", function()
    local before = vim.deepcopy(config.defaults)
    for _, request in ipairs({
      "browser.browser_cmd=calc",
      "dev.binary_path=/tmp/x",
      "install.repo=someone/else",
      "browser.transform=x",
      "browser.keycast.scope=all",
      "no.such.option=1",
      "browser.zoom=",
      "browser.zoom=99",
      "browser.zoom=1e1",
      "browser.zoom=0x2",
      "browser.zoom=nan",
      "browser.zoom=-1",
      "browser.images=big",
      "browser.theme=github|!calc",
      "edit_blocks=yes",
      "browser.display_lang=en;rm",
      "browser.display_lang=open",
      "browser.display_lang=tabs",
      "reset:browser.browser_cmd",
      "reset:reveal",
      "",
    }) do
      sent = {}
      settings.handle("room", "mdview-set:" .. request)
      assert.are_not.equal("", notices(), request)
    end
    for _, request in ipairs({ "nothing", "stop=now", "log=loud", "log.export=/tmp/x", "lang.open=../x", "" }) do
      sent = {}
      settings.handle("room", "mdview-run:" .. request)
      assert.are_not.equal("", notices(), request)
    end
    assert.are.same(before, config.defaults)
  end)

  it("sends the list again after a refused value, so the control goes back", function()
    settings.handle("room", "mdview-set:browser.images=big")
    assert.are.equal(1, #lists())
  end)

  it("knows what setup() named, and takes a change back to it", function()
    config.merge({ browser = { images = "off", cursor_blink = 300 } })
    assert.is_true(shown("browser.images").fromConfig)
    assert.is_false(shown("browser.zoom").fromConfig)
    settings.handle("room", "mdview-set:browser.images=inline")
    assert.is_true(shown("browser.images").changed)
    settings.handle("room", "mdview-set:reset:browser.images")
    assert.are.equal("off", config.defaults.browser.images)
    assert.is_false(shown("browser.images").changed)
    -- A switch over a richer value puts that value back, not just "on".
    settings.handle("room", "mdview-set:browser.cursor_blink=false")
    settings.handle("room", "mdview-set:reset:browser.cursor_blink")
    assert.are.equal(300, config.defaults.browser.cursor_blink)
  end)

  it("keeps a list of folders for the colors: shown, and back after a reset", function()
    local own = { { path = "/work", color = 1 } }
    config.merge({ browser = { buffer_colors = own } })
    assert.are.equal("custom", shown("browser.buffer_colors").value)
    settings.handle("room", "mdview-set:browser.buffer_colors=project")
    assert.are.equal("project", config.defaults.browser.buffer_colors)
    settings.handle("room", "mdview-set:reset:browser.buffer_colors")
    assert.are.same(own, config.defaults.browser.buffer_colors)
  end)

  it("splits the theme into a style and light or dark", function()
    state.set_server(nil)
    settings.handle("room", "mdview-set:browser.theme=plain")
    settings.handle("room", "mdview-set:scheme=dark")
    assert.are.equal("plain-dark", config.defaults.browser.theme)
    settings.handle("room", "mdview-set:browser.theme=catppuccin")
    assert.are.equal("catppuccin-dark", config.defaults.browser.theme)
    settings.handle("room", "mdview-set:scheme=system")
    assert.are.equal("catppuccin", config.defaults.browser.theme)
    settings.handle("room", "mdview-set:browser.theme=nvim")
    assert.are.equal("nvim", config.defaults.browser.theme)
  end)

  it("puts the file patterns back when any file is switched off", function()
    local patterns = vim.deepcopy(config.defaults.ft_pattern)
    settings.handle("room", "mdview-set:any_file=true")
    assert.are.same({ "*" }, config.defaults.ft_pattern)
    settings.handle("room", "mdview-set:any_file=false")
    assert.are.same(patterns, config.defaults.ft_pattern)
  end)

  it("tells the tabs that asked what a command changed, and no other", function()
    require("mdview.bindings.usrcmds").attach()
    vim.cmd("MDView zoom 1.2")
    assert.are.equal(0, #lists())
    settings.handle("a", "mdview-set:list")
    settings.handle("b", "mdview-set:list")
    sent = {}
    vim.cmd("MDView zoom 1.4")
    assert.are.equal(2, #lists())
    vim.cmd("MDView zoom") -- only asks
    assert.are.equal(2, #lists())
    settings.reset()
    vim.cmd("MDView zoom 1.2")
    assert.are.equal(2, #lists())
  end)

  it("runs an action, with an argument it lists", function()
    local log = require("mdview.bindings.usrcmds.log")
    local real, levels = log.show_ring, {}
    log.show_ring = function(level)
      levels[#levels + 1] = level or "all"
    end
    settings.handle("room", "mdview-run:log")
    settings.handle("room", "mdview-run:log=warn")
    log.show_ring = real
    assert.are.same({ "all", 3 }, levels)
  end)

  it("does not open a window in Neovim while it is in visual mode", function()
    local log = require("mdview.bindings.usrcmds.log")
    local real, ran = log.show_ring, 0
    log.show_ring = function()
      ran = ran + 1
    end
    vim.cmd("normal! V")
    settings.handle("room", "mdview-run:log")
    local while_visual = ran
    require("mdview.core.tab_bar").handle("room", "mdview-tab:act:normal")
    log.show_ring = real
    vim.cmd("normal! \27")
    assert.are.equal(0, while_visual)
    assert.is_truthy(notices():find("Neovim is busy", 1, true))
    assert.are.equal(1, ran)
  end)

  it("is reached over /nav, also with click-to-navigate off", function()
    config.defaults.experimental.click_navigate = false
    poll._dispatch({ nav = { { key = "room", href = "mdview-set:list" } } })
    assert.are.equal(1, #lists())
    sent = {}
    poll._dispatch({ nav = { { key = "room", href = "no-such-file.md" } } })
    assert.are.equal(0, #sent)
  end)

  it("reaches the tab that asked when the current buffer has another one", function()
    control.send = orig.send
    local ws = require("mdview.adapter.ws_client")
    local target = require("mdview.helper.target_key")
    local real = { send = ws.send_control, resolve = target.resolve }
    local reached = {}
    ws.send_control = function(key)
      reached[key] = (reached[key] or 0) + 1
    end
    target.resolve = function()
      return "current"
    end
    control.also("asked", function()
      control.send({ zoom = 1.1 })
      control.send({ zoom = 1.1 }, "named")
    end)
    control.send({ zoom = 1.1 })
    ws.send_control, target.resolve = real.send, real.resolve
    assert.are.same({ current = 2, asked = 1, named = 1 }, reached)
  end)
end)
