---@module 'tests.nvim.start_file_spec'
-- `:MDView start file.md` shows that file, whatever buffer is current. It used to
-- open no tab at all on the first start, and the tab of the current buffer while a
-- session was running. The relay and the browser are stand-ins.

---@diagnostic disable: undefined-global, duplicate-set-field

local autocmds = require("mdview.bindings.autocmds")
local browser = require("mdview.adapter.browser")
local browser_cfg = require("mdview.config.browser")
local control = require("mdview.adapter.control")
local live = require("mdview.bindings.autocmds.live_push")
local normalize = require("mdview.helper.normalize")
local orphan = require("mdview.core.orphan_tab")
local prewarm = require("mdview.adapter.prewarm")
local runner = require("mdview.adapter.runner")
local scroll_sync = require("mdview.bindings.autocmds.scroll_sync")
local selection_sync = require("mdview.bindings.autocmds.selection_sync")
local shared = require("mdview.adapter.shared_relay")
local state = require("mdview.core.state")
local stop = require("mdview.bindings.usrcmds.stop")
local ws = require("mdview.adapter.ws_client")

describe(":MDView start <file>", function()
  local undo, dir, front, spawns, opened, content, said, before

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

  local function start(args)
    vim.cmd("MDView start " .. args)
    settle()
  end

  ---@param name string
  ---@param text string
  local function put(name, text)
    vim.fn.writefile({ text }, dir .. "/" .. name)
  end

  --- The document the last opened tab watches, and the text in its room.
  local function shown()
    local key = opened[#opened] and require("lib.nvim.uri").decode(opened[#opened]:match("[?&]key=([^&]*)"))
    return key and vim.fs.basename(key), key and content[key], key
  end

  before_each(function()
    undo, spawns, opened, content, said, before = {}, 0, {}, {}, {}, {}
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
    swap(browser_cfg.defaults, "behavior", "reuse")
    swap(browser_cfg.defaults, "selection_sync", true)
    swap(browser, "open", function(url)
      opened[#opened + 1] = url
      return { open_mode = "default" }
    end)
    swap(control, "await_tab", function() end)
    swap(autocmds, "attach", function() end)
    swap(orphan, "claim", function(_, _, _, done)
      done(false)
    end)
    swap(prewarm, "_wanted", false)
    swap(runner, "stop_server", function() end)
    swap(shared, "enabled", function()
      return false
    end)
    swap(state, "ensure_proc_started", function()
      spawns = spawns + 1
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
    swap(ws, "send_content", function(key, lines)
      content[key] = table.concat(lines, "\n")
    end)
    swap(vim, "notify", function(msg)
      said[#said + 1] = msg
    end)
    local token, port = state.get_token(), vim.g.mdview_server_port
    state.set_token("spec-token")
    live._last_doc = {}
    undo[#undo + 1] = function()
      stop.stop(false)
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
    put("front.md", "in front")
    put("other.md", "the other one")
    front = vim.fn.bufadd(dir .. "/front.md")
    vim.fn.bufload(front)
    vim.bo[front].filetype = "markdown"
    vim.api.nvim_set_current_buf(front)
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

  it("opens the tab of the file and leaves the window alone", function()
    start("other.md")
    local name, text, key = shown()
    assert.are.equal("other.md", name)
    assert.are.equal("the other one", text)
    assert.are.equal(1, #opened)
    assert.are.equal(1, spawns)
    assert.are.equal(front, vim.api.nvim_get_current_buf())
    assert.are.equal(key, state.get_preview_key())
    assert.are.equal(normalize.path(dir .. "/other.md"), key, "the room is not the one of the document")
  end)

  it("opens the tab of the file while a session runs", function()
    start("")
    assert.are.equal("front.md", (shown()))
    start("other.md")
    local name, text = shown()
    assert.are.equal("other.md", name)
    assert.are.equal("the other one", text)
    assert.are.equal(1, spawns)
  end)

  it("shows the unsaved text of a buffer that has the file open", function()
    local buf = vim.fn.bufadd(dir .. "/other.md")
    vim.fn.bufload(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "not saved yet" })
    start("other.md")
    assert.are.equal("not saved yet", select(2, shown()))
  end)

  for args, name in pairs({
    ["my notes.md"] = "my notes.md",
    ["my\\ notes.md"] = "my notes.md",
    ['"my notes.md"'] = "my notes.md",
    ["$MDVIEW_SPEC.md"] = "$MDVIEW_SPEC.md",
    ["\\$MDVIEW_SPEC.md"] = "$MDVIEW_SPEC.md",
    ["issue #12.md"] = "issue #12.md",
    ["a\\#b.md port=43000"] = "a#b.md",
    ["$MDVIEW_SPEC/x.md"] = "x.md",
  }) do
    it("finds " .. args, function()
      vim.env.MDVIEW_SPEC = dir
      undo[#undo + 1] = function()
        vim.env.MDVIEW_SPEC = nil
      end
      put(name, "text of " .. name)
      start(args)
      local got, text = shown()
      assert.are.equal(name, got, table.concat(said, " | "))
      assert.are.equal("text of " .. name, text)
    end)
  end

  for what, args in pairs({ ["no such file"] = "gone.md", ["not a file"] = "folder", ["not a file mdview"] = "x.bin" }) do
    it("starts no server and says so: " .. what, function()
      vim.fn.mkdir(dir .. "/folder")
      put("x.bin", "x")
      local bufs = #vim.api.nvim_list_bufs()
      start(args .. " port=43000")
      local text = table.concat(said, " | ")
      assert.is_truthy(text:find(what, 1, true), text)
      assert.is_truthy(text:find(args, 1, true), text)
      assert.are.equal(0, spawns)
      assert.are.same({}, opened)
      assert.is_nil(state.get_server())
      assert.are_not.equal(43000, require("mdview.config").defaults.server_port)
      assert.are.equal(bufs, #vim.api.nvim_list_bufs())
    end)
  end

  it("positions in the buffer in front do not reach the tab of the other file", function()
    local scrolls, selections = 0, 0
    swap(ws, "send_scroll", function()
      scrolls = scrolls + 1
    end)
    swap(control, "send", function()
      selections = selections + 1
      return true
    end)
    start("other.md")
    selection_sync.reset()
    scroll_sync.send_current_position(front)
    selection_sync.send_current_selection(front)
    assert.are.same({ 0, 0 }, { scrolls, selections })
    -- The preview follows an edit in front, and then its positions too.
    live.push_buffer_changes(front)
    scroll_sync.send_current_position(front)
    selection_sync.send_current_selection(front)
    assert.are.same({ 1, 1 }, { scrolls, selections })
  end)
end)
