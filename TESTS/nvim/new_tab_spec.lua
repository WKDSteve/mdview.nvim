---@module 'tests.nvim.new_tab_spec'
-- `browser.behavior = "new_tab"`: every document has one tab. A tab that `:MDView
-- start` or `:MDView open` opened counts, so coming back to its document opens no
-- second one. The relay and the browser are stand-ins.

---@diagnostic disable: undefined-global, duplicate-set-field

local autocmds = require("mdview.bindings.autocmds")
local browser = require("mdview.adapter.browser")
local browser_cfg = require("mdview.config.browser")
local buffer_switch = require("mdview.bindings.autocmds.buffer_switch")
local control = require("mdview.adapter.control")
local hub = require("mdview.bindings.autocmds.enter_hub")
local live = require("mdview.bindings.autocmds.live_push")
local orphan = require("mdview.core.orphan_tab")
local prewarm = require("mdview.adapter.prewarm")
local runner = require("mdview.adapter.runner")
local pin = require("mdview.core.pin")
local shared = require("mdview.adapter.shared_relay")
local state = require("mdview.core.state")
local stop = require("mdview.bindings.usrcmds.stop")
local ws = require("mdview.adapter.ws_client")

describe("one tab per document under new_tab", function()
  local undo, dir, opened, before, taken, broken

  local function swap(tbl, key, value)
    local old = tbl[key]
    undo[#undo + 1] = function()
      tbl[key] = old
    end
    tbl[key] = value
  end

  local function settle()
    vim.wait(50, function()
      return false
    end, 5)
  end

  ---@param name string
  local function enter(name)
    local buf = vim.fn.bufadd(dir .. "/" .. name)
    vim.fn.bufload(buf)
    vim.bo[buf].filetype = "markdown"
    vim.api.nvim_set_current_buf(buf)
    settle()
  end

  ---@param command string
  local function mdview(command)
    vim.cmd("MDView " .. command)
    settle()
  end

  --- The documents the tabs were opened for, in order.
  local function tabs()
    return table.concat(
      vim.tbl_map(function(url)
        return vim.fs.basename(require("lib.nvim.uri").decode(url:match("[?&]key=([^&]*)")))
      end, opened),
      " "
    )
  end

  before_each(function()
    undo, opened, before, taken, broken = {}, {}, {}, false, false
    pcall(autocmds.teardown)
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    dir = assert(vim.uv.fs_realpath(dir))
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      before[buf] = true
    end
    local cwd, prev_buf = vim.fn.getcwd(), vim.api.nvim_get_current_buf()
    vim.api.nvim_set_current_dir(dir)
    undo[#undo + 1] = function()
      vim.api.nvim_set_current_buf(prev_buf)
      vim.api.nvim_set_current_dir(cwd)
    end
    swap(browser_cfg.defaults, "open_mode", "default")
    swap(browser_cfg.defaults, "require_display", false)
    swap(browser_cfg.defaults, "behavior", "new_tab")
    swap(browser_cfg.defaults, "browser_autostart", true)
    swap(browser, "open", function(url)
      if broken then
        return nil, "no browser"
      end
      opened[#opened + 1] = url
      return { open_mode = "default" }
    end)
    swap(control, "await_tab", function() end)
    swap(autocmds, "attach", buffer_switch.attach)
    swap(orphan, "claim", function(_, _, _, done)
      done(taken)
    end)
    swap(prewarm, "_wanted", false)
    swap(runner, "stop_server", function() end)
    swap(shared, "enabled", function()
      return false
    end)
    swap(state, "ensure_proc_started", function()
      local proc = {
        handle = {
          is_closing = function()
            return false
          end,
        },
      }
      state.set_proc(proc)
      return proc, nil
    end)
    swap(ws, "send_close", function() end)
    swap(ws, "send_doc", function() end)
    swap(ws, "wait_ready", function(cb)
      cb(true)
    end)
    swap(ws, "send_content", function() end)
    swap(vim, "notify", function() end)
    local token, port = state.get_token(), vim.g.mdview_server_port
    state.set_token("spec-token")
    live._last_doc = {}
    undo[#undo + 1] = function()
      pin.clear()
      stop.stop(false)
      hub.reset()
      buffer_switch.reset()
      state.set_proc(nil)
      state.set_browser(nil)
      state.set_token(token)
      live._last_doc = {}
      vim.g.mdview_server_port = port
    end
    if vim.fn.exists(":MDView") ~= 2 then
      require("mdview.bindings.usrcmds").attach()
      undo[#undo + 1] = function()
        vim.api.nvim_del_user_command("MDView")
      end
    end
    for _, name in ipairs({ "a.md", "b.md", "c.md" }) do
      vim.fn.writefile({ "text of " .. name }, dir .. "/" .. name)
    end
    enter("a.md")
  end)

  after_each(function()
    for i = #undo, 1, -1 do
      undo[i]()
    end
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if not before[buf] then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
    vim.fn.delete(dir, "rf")
  end)

  it("a document the session started with", function()
    mdview("start")
    assert.are.equal("a.md", tabs())
    enter("b.md")
    enter("a.md")
    enter("b.md")
    assert.are.equal("a.md b.md", tabs())
  end)

  it("a file named on :MDView start", function()
    mdview("start c.md")
    enter("b.md")
    enter("c.md")
    assert.are.equal("c.md b.md", tabs())
  end)

  it("a tab taken over from an ended session", function()
    taken = true
    mdview("start")
    assert.are.equal("", tabs())
    enter("b.md")
    enter("a.md")
    assert.are.equal("b.md", tabs())
  end)

  it("a document opened with :MDView open", function()
    mdview("start")
    mdview("pin")
    enter("b.md")
    mdview("open")
    mdview("pin off")
    enter("a.md")
    enter("b.md")
    assert.are.equal("a.md b.md", tabs())
  end)

  it("but a document whose tab could not be opened gets one on the return", function()
    broken = true
    mdview("start")
    broken = false
    enter("b.md")
    enter("a.md")
    assert.are.equal("b.md a.md", tabs())
  end)
end)
