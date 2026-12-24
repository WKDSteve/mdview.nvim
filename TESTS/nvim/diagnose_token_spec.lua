---@module 'tests.nvim.diagnose_token_spec'
-- `:MDView diagnose` writes a report to hand on. The token of a session lets its
-- holder read and drive the preview, so it is nowhere in the report, the buffer
-- that opens on it, or what the command says.

---@diagnostic disable: undefined-global, duplicate-set-field

local adapter_log = require("mdview.adapter.log")
local browser_cfg = require("mdview.config.browser")
local diagnostics = require("mdview.diagnostics")
local log = require("mdview.helper.log")
local relay_http = require("mdview.adapter.relay_http")
local state = require("mdview.core.state")
local uri = require("mdview.helper.uri")

-- With characters that are escaped in a URL, and magic in a Lua pattern.
local TOKEN = "s3cr3t-%+/tok.en=*[now]"
local EARLIER = "9f8e7d6c5b4a-earlier-session"
local FOREIGN = "0a1b2c3d-other-instance"

describe(":MDView diagnose and the session token", function()
  local undo, path

  local function swap(tbl, key, value)
    local old = tbl[key]
    undo[#undo + 1] = function()
      tbl[key] = old
    end
    tbl[key] = value
  end

  ---@param text string
  ---@param where string
  local function assert_clean(text, where)
    -- "tok.en": a part of TOKEN after an escaped character, for one that is only cut short.
    for _, token in ipairs({ TOKEN, "tok.en", EARLIER, FOREIGN }) do
      assert.is_nil(text:find(token, 1, true), ("%s names %s:\n%s"):format(where, token, text))
    end
  end

  before_each(function()
    undo = {}
    path = vim.fn.tempname() .. ".txt"
    local token, proc = state.get_token(), state.get_proc()
    undo[#undo + 1] = function()
      state.set_token(token)
      state.set_proc(proc)
    end
    state.set_token(EARLIER)
    state.set_token(TOKEN)
    state.set_proc({
      handle = {
        is_closing = function()
          return false
        end,
      },
    })
    swap(relay_http, "request_sync", function(_, _, target)
      return "no route " .. target .. "?token=" .. TOKEN
    end)
  end)

  after_each(function()
    for i = #undo, 1, -1 do
      undo[i]()
    end
    vim.fn.delete(path)
  end)

  it("is nowhere in the file, the opened buffer and the messages", function()
    log.debug("Opening browser: http://localhost:1/?key=a&token=" .. uri.encode(TOKEN) .. "&theme=github")
    log.debug("handoff url=" .. uri.encode("?key=a&token=" .. TOKEN, "rfc2396"))
    log.debug("spawn " .. vim.inspect({ "--port", "1", "--token", TOKEN }))
    log.debug("header Authorization: Bearer " .. TOKEN .. "\nMDVIEW_TOKEN=" .. TOKEN .. "\nraw " .. TOKEN)
    log.debug("the session before had " .. EARLIER)
    log.debug("GET /attach?token=" .. FOREIGN .. "&client=1 and token%3D" .. FOREIGN .. "%26x")
    log.debug('{"port":1,"token":"' .. FOREIGN .. '"} --token ' .. FOREIGN .. " authorization: bearer " .. FOREIGN)
    adapter_log.append("[client] transport active: " .. TOKEN)
    local said = {}
    swap(vim, "notify", function(msg)
      said[#said + 1] = msg
    end)
    local tab = vim.api.nvim_get_current_tabpage()
    require("mdview.bindings.usrcmds.diagnose").run(path)
    local buf = vim.api.nvim_get_current_buf()
    local shown = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    if vim.api.nvim_get_current_tabpage() ~= tab then
      vim.cmd("tabclose")
    end
    vim.api.nvim_buf_delete(buf, { force = true })
    local report = table.concat(vim.fn.readfile(path), "\n")

    assert_clean(report, "the file")
    assert_clean(shown, "the buffer")
    assert_clean(table.concat(said, "\n"), "the message")
    -- What the report is for is still there.
    assert.are.equal(report, shown)
    assert.is_truthy(report:find("Opening browser: http://localhost:1/?key=a&token=<redacted>&theme=github", 1, true))
    assert.is_truthy(report:find("client reports:%s+<redacted>"))
    assert.is_truthy(report:find("GET /attach?token=<redacted>&client=1", 1, true))
    assert.is_truthy(report:find("session token set:%s+true"))
  end)

  it("is not in a configured URL either", function()
    swap(browser_cfg.defaults, "open_url", "http://localhost:1/?token=" .. FOREIGN)
    assert_clean(table.concat(diagnostics.collect(), "\n"), "the report")
  end)
end)
