---@module 'tests.nvim.auto_reload_spec'
-- Reload on external changes (bindings/autocmds/auto_reload): a buffer in front
-- whose file was changed on disk behind Neovim's back is reloaded without a
-- focus event, one with unsaved changes never is.

---@diagnostic disable: undefined-global, duplicate-set-field

local reload = require("mdview.bindings.autocmds.auto_reload")
local ws_client = require("mdview.adapter.ws_client")
local live_push = require("mdview.bindings.autocmds.live_push")

describe("reload on external changes", function()
  local dir, file, saved, pushed, bufs_before

  --- Write `lines` to `file` with a modification time that differs from the
  --- last one, however fast the test runs (a coarse file system clock).
  local function write(lines, mtime)
    vim.fn.writefile(lines, file)
    vim.uv.fs_utime(file, mtime, mtime)
  end

  before_each(function()
    saved = { wait_ready = ws_client.wait_ready, push = live_push.push_buffer_changes }
    pushed = {}
    ws_client.wait_ready = function(cb)
      cb(true)
    end
    live_push.push_buffer_changes = function(buf, opts)
      pushed[#pushed + 1] = { buf = buf, opts = opts }
    end
    bufs_before = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      bufs_before[b] = true
    end
    -- An empty buffer of this case: `:edit` reuses an empty, unnamed one, and
    -- what the file's filetype sets up there (keymaps) would stay behind.
    vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(true, false))
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    file = vim.fs.joinpath(dir, "doc.md")
    write({ "# one" }, 1000000000)
    vim.cmd.edit(vim.fn.fnameescape(file))
  end)

  after_each(function()
    ws_client.wait_ready, live_push.push_buffer_changes = saved.wait_ready, saved.push
    reload.stop()
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not bufs_before[b] then
        pcall(vim.api.nvim_buf_delete, b, { force = true })
      end
    end
    vim.fn.delete(dir, "rf")
  end)

  it("reloads the buffer in front when its file changed, and pushes it", function()
    write({ "# two", "text" }, 1000000100)
    reload.tick()
    assert.are.same({ "# two", "text" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    assert.is_false(vim.bo.modified)
    assert.are.equal(1, #pushed)
    assert.are.equal(vim.api.nvim_get_current_buf(), pushed[1].buf)
    assert.is_true(pushed[1].opts.full)
  end)

  it("does nothing, and pushes nothing, when the file did not change", function()
    reload.tick()
    assert.are.same({ "# one" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    assert.are.equal(0, #pushed)
  end)

  it("never overwrites unsaved changes", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# mine" })
    assert.is_true(vim.bo.modified)
    write({ "# theirs" }, 1000000100)
    reload.tick()
    assert.are.same({ "# mine" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    assert.is_true(vim.bo.modified)
    assert.are.equal(0, #pushed)
  end)

  it("leaves a deleted file alone", function()
    vim.fn.delete(file)
    reload.tick()
    assert.are.same({ "# one" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    assert.are.equal(0, #pushed)
  end)

  it("reloads a buffer shown in another window of the tab, but pushes only the one in front", function()
    local other_file = vim.fs.joinpath(dir, "other.md")
    vim.fn.writefile({ "# other" }, other_file)
    vim.uv.fs_utime(other_file, 1000000000, 1000000000)
    local front = vim.api.nvim_get_current_buf()
    vim.cmd.vsplit(vim.fn.fnameescape(other_file))
    local other = vim.api.nvim_get_current_buf()
    vim.cmd.wincmd("p")
    assert.are.equal(front, vim.api.nvim_get_current_buf())
    vim.fn.writefile({ "# other, changed" }, other_file)
    vim.uv.fs_utime(other_file, 1000000100, 1000000100)
    reload.tick()
    assert.are.same({ "# other, changed" }, vim.api.nvim_buf_get_lines(other, 0, -1, false))
    assert.are.equal(0, #pushed)
    vim.cmd.only()
  end)

  it("stays out of the way while Neovim is not in Normal mode", function()
    local saved_mode = vim.api.nvim_get_mode
    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    write({ "# two" }, 1000000100)
    reload.tick()
    vim.api.nvim_get_mode = saved_mode
    assert.are.same({ "# one" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it("stays out of the way while an operator is pending", function()
    local saved_mode = vim.api.nvim_get_mode
    vim.api.nvim_get_mode = function()
      return { mode = "no", blocking = false }
    end
    write({ "# two" }, 1000000100)
    reload.tick()
    vim.api.nvim_get_mode = saved_mode
    assert.are.same({ "# one" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it("starts a timer that checks, and stops it", function()
    local bcfg = require("mdview.config.browser").defaults
    local saved_cfg = { bcfg.auto_reload, bcfg.auto_reload_ms }
    bcfg.auto_reload, bcfg.auto_reload_ms = true, 200
    write({ "# two" }, 1000000100)
    reload.attach()
    local ok = vim.wait(2000, function()
      return vim.api.nvim_buf_get_lines(0, 0, -1, false)[1] == "# two"
    end, 50)
    reload.stop()
    bcfg.auto_reload, bcfg.auto_reload_ms = saved_cfg[1], saved_cfg[2]
    assert.is_true(ok, "the timer reloaded the buffer")
  end)

  it("starts no timer with browser.auto_reload = false", function()
    local bcfg = require("mdview.config.browser").defaults
    local saved_cfg = { bcfg.auto_reload, bcfg.auto_reload_ms }
    bcfg.auto_reload, bcfg.auto_reload_ms = false, 200
    write({ "# two" }, 1000000100)
    reload.attach()
    vim.wait(700, function()
      return false
    end, 50)
    reload.stop()
    bcfg.auto_reload, bcfg.auto_reload_ms = saved_cfg[1], saved_cfg[2]
    assert.are.same({ "# one" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)
end)
