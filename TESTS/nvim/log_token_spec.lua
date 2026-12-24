---@module 'tests.nvim.log_token_spec'
-- The plugin log (`:MDView log`, `log export`), the relay's output (`:MDView
-- weblogs`, the persistent relay log) and their debug messages get copied into
-- bug reports. The session token is in none of them.

---@diagnostic disable: undefined-global, duplicate-set-field

local adapter_log = require("mdview.adapter.log")
local defaults = require("mdview.config").defaults
local log = require("mdview.helper.log")
local log_view = require("mdview.bindings.usrcmds.log")
local state = require("mdview.core.state")
local uri = require("mdview.helper.uri")
local weblogs = require("mdview.bindings.usrcmds.show_weblogs")

-- With characters that are escaped in a URL, and magic in a Lua pattern.
local TOKEN = "l0gs3cr3t-%+/tok.en=*[now]"
local FOREIGN = "4e5f6a7b-other-instance"

describe("the logs and the session token", function()
  local undo, path

  ---@param text string
  ---@param where string
  local function assert_clean(text, where)
    -- "tok.en": what is left of TOKEN when it is only cut short.
    for _, token in ipairs({ TOKEN, "tok.en", FOREIGN }) do
      assert.is_nil(text:find(token, 1, true), ("%s names %s:\n%s"):format(where, token, text))
    end
  end

  --- What `show` puts on the screen; its window and buffer are gone afterwards.
  ---@param show fun()
  ---@return string
  local function shown(show)
    local prev_win, prev_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    show()
    assert.is_true(vim.wait(1000, function()
      return vim.api.nvim_get_current_buf() ~= prev_buf
    end, 5))
    local buf = vim.api.nvim_get_current_buf()
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    if vim.api.nvim_get_current_win() ~= prev_win then
      vim.cmd("close")
      vim.api.nvim_set_current_win(prev_win)
    end
    vim.api.nvim_win_set_buf(prev_win, prev_buf)
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    return text
  end

  before_each(function()
    undo = {}
    path = vim.fs.normalize(vim.fn.tempname()) .. ".log"
    local token, enabled, file = state.get_token(), adapter_log.file_log_state()
    undo[#undo + 1] = function()
      state.set_token(token)
      adapter_log.set_file_log(enabled)
      adapter_log.set_file_log_path(file)
      adapter_log.setup({ debug = false })
    end
    state.set_token(TOKEN)
  end)

  after_each(function()
    for i = #undo, 1, -1 do
      undo[i]()
    end
    vim.fn.delete(path)
  end)

  it(":MDView log, its export and its debug message do not name it", function()
    local said, notify, preview = {}, vim.notify, defaults.debug_preview
    undo[#undo + 1] = function()
      vim.notify, defaults.debug_preview = notify, preview
    end
    vim.notify = function(msg)
      said[#said + 1] = msg
    end
    defaults.debug_preview = true
    log.debug("Opening browser: http://localhost:1/?key=a&token=" .. uri.encode(TOKEN) .. "&hl=x", nil, "spec", true)
    log.debug("raw " .. TOKEN .. " GET /attach?token=" .. FOREIGN .. "&client=1", nil, "spec", true)
    vim.wait(1000, function()
      return #said >= 2
    end, 5)
    local view = shown(function()
      log_view.show_ring(nil)
    end)
    log_view.export_ring(path)
    local export = table.concat(vim.fn.readfile(path), "\n")

    assert_clean(view, ":MDView log")
    assert_clean(export, "the export")
    assert_clean(table.concat(said, "\n"), "the message")
    -- The entry itself is still there, in all three.
    for _, text in ipairs({ view, export, table.concat(said, "\n") }) do
      assert.is_truthy(text:find("Opening browser: http://localhost:1/?key=a&token=<redacted>&hl=x", 1, true), text)
    end
  end)

  it(":MDView weblogs, the relay log file and the debug echo do not name it", function()
    adapter_log.set_file_log(true)
    adapter_log.set_file_log_path(path)
    adapter_log.setup({ debug = true })
    vim.cmd("messages clear")
    -- In a libuv callback, where the relay's output arrives.
    local done, ok, err = false, nil, nil
    local timer = assert(vim.uv.new_timer())
    timer:start(0, 0, function()
      timer:close()
      ok, err = pcall(function()
        adapter_log.append("[client] log-token-spec " .. TOKEN .. "\npreview: http://x/?token=" .. FOREIGN .. "&a=1")
        adapter_log.append(
          'args={ "--token", "' .. TOKEN .. '" }\n\27[31mred ' .. TOKEN:sub(1, 4) .. "\27[0m" .. TOKEN:sub(5)
        )
      end)
      done = true
    end)
    assert.is_true(vim.wait(1000, function()
      return done
    end, 5))
    assert.is_true(ok, err)
    local echoed = ""
    vim.wait(1000, function()
      echoed = vim.fn.execute("messages")
      return echoed:find("red ", 1, true) ~= nil
    end, 5)
    adapter_log.setup({ debug = false })
    local view = shown(weblogs.run)
    local file = table.concat(vim.fn.readfile(path), "\n")

    assert_clean(view, ":MDView weblogs")
    assert_clean(file, "the relay log file")
    assert_clean(echoed, "the echo")
    for _, text in ipairs({ view, file, echoed }) do
      assert.is_truthy(text:find("[client] log-token-spec <redacted>", 1, true), text)
      assert.is_truthy(text:find("preview: http://x/?token=<redacted>&a=1", 1, true), text)
    end
  end)
end)
