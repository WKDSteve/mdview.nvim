---@module 'tests.nvim.rename_not_a_document_spec'
-- `any_file`: opening a terminal must not take the preview over. `:terminal` names its buffer (BufFilePost) before it
-- sets 'buftype', and the push that announces a renamed document ran in between: the tab showed an empty document
-- called "term://…". Many a plugin's scratch buffer is made in the same order.

---@diagnostic disable: undefined-global, duplicate-set-field

local config = require("mdview.config")
local live = require("mdview.bindings.autocmds.live_push")
local ws = require("mdview.adapter.ws_client")

describe("a buffer that is named before it gets its buftype", function()
  local orig, group, pushed, home

  before_each(function()
    orig = {
      any_file = config.defaults.any_file,
      ft_pattern = config.defaults.ft_pattern,
      content = ws.send_content,
      doc = ws.send_doc,
      ready = ws.wait_ready,
    }
    home = vim.api.nvim_get_current_buf()
    config.defaults.any_file = true
    config.defaults.ft_pattern = { "*" }
    pushed = {}
    ws.send_content = function(_, lines)
      pushed[#pushed + 1] = table.concat(lines, "\n")
    end
    ws.send_doc = function() end
    ws.wait_ready = function(cb)
      cb(true)
    end
    group = vim.api.nvim_create_augroup("MdviewSpecRename", { clear = true })
    live.attach(group)
  end)

  after_each(function()
    vim.api.nvim_del_augroup_by_id(group)
    live._cancel_pending()
    vim.api.nvim_set_current_buf(home)
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if b ~= home then
        vim.api.nvim_buf_delete(b, { force = true })
      end
    end
    config.defaults.any_file, config.defaults.ft_pattern = orig.any_file, orig.ft_pattern
    ws.send_content, ws.send_doc, ws.wait_ready = orig.content, orig.doc, orig.ready
  end)

  ---@param buftype string set after the name, as `:terminal` does
  ---@return nil
  local function named(buftype)
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "the text" })
    vim.cmd.file(vim.fn.fnameescape(vim.fn.tempname()))
    vim.bo[buf].buftype = buftype
    vim.wait(200, function()
      return #pushed > 0
    end, 5)
  end

  it("is not pushed", function()
    named("nofile")
    assert.are.same({}, pushed)
  end)

  it("a document that got another name still is", function()
    named("")
    assert.are.same({ "the text" }, pushed)
  end)
end)
