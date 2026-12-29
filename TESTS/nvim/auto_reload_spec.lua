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
    -- Neovim 0.13 watches the files of 'autoread' buffers and reloads them by
    -- itself: off here, so that only a timer of this module could.
    local saved_autoread = vim.go.autoread
    vim.go.autoread = false
    bcfg.auto_reload, bcfg.auto_reload_ms = false, 200
    write({ "# two" }, 1000000100)
    reload.attach()
    vim.wait(700, function()
      return false
    end, 50)
    reload.stop()
    bcfg.auto_reload, bcfg.auto_reload_ms = saved_cfg[1], saved_cfg[2]
    vim.go.autoread = saved_autoread
    assert.are.same({ "# one" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  -- ---- buffers no window shows, and the rooms of the preview ------------------

  -- The document of a buffer as a room names it: by the buffer name, which has
  -- symlinks resolved (macOS: the temp folder lies behind one).
  local function doc_of(buf)
    return require("mdview.helper.normalize").path(vim.api.nvim_buf_get_name(buf))
  end

  --- `file` hidden behind `other.md`, and shown by the preview room `room`.
  local function hidden_with_room(room)
    local hidden = vim.api.nvim_get_current_buf()
    local other = vim.fs.joinpath(dir, "other.md")
    vim.fn.writefile({ "# other" }, other)
    vim.cmd.edit(vim.fn.fnameescape(other))
    live_push._last_doc[room] = doc_of(hidden)
    return hidden
  end

  it("reloads a hidden buffer and pushes it into the room that shows it", function()
    local hidden = hidden_with_room("room-a")
    write({ "# two" }, 1000000100)
    reload.tick()
    live_push._last_doc["room-a"] = nil
    assert.are.same({ "# two" }, vim.api.nvim_buf_get_lines(hidden, 0, -1, false))
    assert.are.equal(1, #pushed)
    assert.are.equal(hidden, pushed[1].buf)
    assert.are.equal("room-a", pushed[1].opts.room)
    assert.is_true(pushed[1].opts.full)
  end)

  it("reloads a hidden buffer without entering it, so no preview switches over to it", function()
    local hidden = hidden_with_room("room-q")
    live_push._last_doc["room-q"] = nil
    local entered = {}
    local id = vim.api.nvim_create_autocmd("BufEnter", {
      callback = function(ev)
        entered[#entered + 1] = ev.buf
      end,
    })
    write({ "# two" }, 1000000100)
    reload.tick()
    vim.api.nvim_del_autocmd(id)
    assert.are.same({ "# two" }, vim.api.nvim_buf_get_lines(hidden, 0, -1, false))
    assert.are.same({}, entered)
  end)

  it("reloads a buffer of another tab", function()
    local first = vim.api.nvim_get_current_buf()
    vim.cmd.tabnew()
    write({ "# two" }, 1000000100)
    reload.tick()
    assert.are.same({ "# two" }, vim.api.nvim_buf_get_lines(first, 0, -1, false))
    vim.cmd.tabclose()
  end)

  it("sees a change through the folder watcher, without waiting for the timer", function()
    local bcfg = require("mdview.config.browser").defaults
    local saved_cfg = { bcfg.auto_reload, bcfg.auto_reload_ms }
    bcfg.auto_reload, bcfg.auto_reload_ms = true, 600000
    local hidden = hidden_with_room("room-w")
    reload.attach()
    assert.is_true(#reload.watched() >= 1)
    write({ "# watched" }, 1000000100)
    local ok = vim.wait(3000, function()
      return vim.api.nvim_buf_get_lines(hidden, 0, -1, false)[1] == "# watched" and #pushed > 0
    end, 20)
    reload.stop()
    live_push._last_doc["room-w"] = nil
    bcfg.auto_reload, bcfg.auto_reload_ms = saved_cfg[1], saved_cfg[2]
    assert.is_true(ok, "the watcher reloaded and pushed the hidden buffer")
    assert.are.same({}, reload.watched())
  end)

  it("ends the watch of a folder that is deleted, and watches it again when it is back", function()
    local bcfg = require("mdview.config.browser").defaults
    local saved_cfg = { bcfg.auto_reload, bcfg.auto_reload_ms }
    bcfg.auto_reload, bcfg.auto_reload_ms = true, 600000
    local events = 0
    local new_fs_event = vim.uv.new_fs_event
    -- The real handle, with its events counted. On Windows the handle of a deleted folder never stops answering: the
    -- count is capped, so a failure is a red case and not a Neovim that hangs.
    vim.uv.new_fs_event = function()
      local handle = new_fs_event()
      return {
        start = function(_, path, flags, cb)
          return handle:start(path, flags, function(...)
            events = events + 1
            if events >= 500 then
              handle:stop()
            end
            cb(...)
          end)
        end,
        stop = function()
          return handle:stop()
        end,
        close = function()
          return handle:close()
        end,
      }
    end
    reload.attach()
    vim.uv.new_fs_event = new_fs_event
    local before = #reload.watched()
    vim.fn.delete(dir, "rf")
    vim.wait(500, function()
      return events >= 500
    end, 10)
    local seen = events
    local after = #reload.watched()
    vim.fn.mkdir(dir, "p")
    reload.rewatch()
    local again = #reload.watched()
    reload.stop()
    bcfg.auto_reload, bcfg.auto_reload_ms = saved_cfg[1], saved_cfg[2]
    assert.are.equal(1, before)
    assert.is_true(seen < 100, seen .. " events for one deleted folder")
    if vim.fn.has("win32") == 1 then
      assert.are.equal(0, after)
    end
    assert.are.equal(1, again)
  end)

  it("ends the watch only for the path of the folder itself, not for a shortened name in it", function()
    local bcfg = require("mdview.config.browser").defaults
    local saved_cfg = { bcfg.auto_reload, bcfg.auto_reload_ms }
    bcfg.auto_reload, bcfg.auto_reload_ms = true, 600000
    local watched, answer
    local new_fs_event = vim.uv.new_fs_event
    vim.uv.new_fs_event = function()
      return {
        start = function(_, path, _, cb)
          watched, answer = path, cb
          return 0
        end,
        stop = function() end,
        close = function() end,
      }
    end
    reload.attach()
    vim.uv.new_fs_event = new_fs_event
    -- what Windows reports for a plain change below a short 8.3 path
    answer(nil, "\\0\\file.md")
    local after_change = #reload.watched()
    answer(nil, watched)
    local after_delete = #reload.watched()
    reload.stop()
    bcfg.auto_reload, bcfg.auto_reload_ms = saved_cfg[1], saved_cfg[2]
    assert.are.equal(1, after_change)
    assert.are.equal(0, after_delete)
  end)

  it("pushes a buffer Neovim reloaded by itself into its room", function()
    local bcfg = require("mdview.config.browser").defaults
    local saved_cfg = { bcfg.auto_reload, bcfg.auto_reload_ms }
    bcfg.auto_reload, bcfg.auto_reload_ms = true, 600000
    local buf = vim.api.nvim_get_current_buf()
    live_push._last_doc["room-n"] = doc_of(buf)
    reload.attach()
    write({ "# by neovim" }, 1000000100)
    -- What FocusGained does.
    vim.cmd.checktime()
    local ok = vim.wait(2000, function()
      return #pushed > 0
    end, 20)
    reload.stop()
    live_push._last_doc["room-n"] = nil
    bcfg.auto_reload, bcfg.auto_reload_ms = saved_cfg[1], saved_cfg[2]
    assert.is_true(ok)
    assert.are.equal(buf, pushed[1].buf)
    assert.are.equal("room-n", pushed[1].opts.room)
  end)

  it("marks a buffer with unsaved changes stale instead of reloading it", function()
    local buf = vim.api.nvim_get_current_buf()
    reload.tick()
    reload.visit(buf)
    -- What the session's BufReadPost records.
    reload.rewatch()
    local bcfg = require("mdview.config.browser").defaults
    local saved_cfg = { bcfg.auto_reload, bcfg.auto_reload_ms }
    bcfg.auto_reload, bcfg.auto_reload_ms = true, 600000
    reload.attach()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# mine" })
    assert.is_false(reload.is_stale(buf))
    write({ "# theirs" }, 1000000100)
    reload.tick()
    assert.is_true(reload.is_stale(buf))
    assert.are.same({ "# mine" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    local entry
    for _, group in ipairs(require("mdview.core.tab_bar").group_list()) do
      for _, e in ipairs(group.buffers) do
        entry = e.id == buf and e or entry
      end
    end
    assert.is_true(entry.stale)
    -- What FocusGained does: Neovim warns, the mark stays.
    vim.cmd("silent! checktime")
    assert.is_true(reload.is_stale(buf))
    vim.cmd("silent write!")
    assert.is_false(reload.is_stale(buf))
    reload.stop()
    bcfg.auto_reload, bcfg.auto_reload_ms = saved_cfg[1], saved_cfg[2]
  end)

  it("syncs everything on request and says what it did", function()
    local hidden = hidden_with_room("room-s")
    write({ "# synced" }, 1000000100)
    local result = reload.sync_all()
    live_push._last_doc["room-s"] = nil
    assert.are.same({ "# synced" }, vim.api.nvim_buf_get_lines(hidden, 0, -1, false))
    assert.are.equal(1, result.docs)
    assert.are.equal(1, result.reloaded)
    assert.are.same({}, result.stale)
    assert.are.equal("room-s", pushed[1].opts.room)
    assert.are.equal("Synced 1 document(s), 1 reloaded from disk", reload.describe(result))
    assert.are.equal(
      "Synced 0 document(s), 0 reloaded from disk; unsaved changes in Neovim, not reloaded: a.md",
      reload.describe({ docs = 0, reloaded = 0, stale = { "a.md" } })
    )
  end)

  it("answers the Sync button of the bars with a notice to that tab", function()
    local control = require("mdview.adapter.control")
    local saved_send, sent = control.send, {}
    control.send = function(fields, room)
      sent[#sent + 1] = { fields = fields, room = room }
      return true
    end
    local hidden = hidden_with_room("room-b")
    write({ "# button" }, 1000000100)
    require("mdview.core.tab_bar").handle("room-b", "mdview-tab:sync")
    control.send = saved_send
    live_push._last_doc["room-b"] = nil
    assert.are.same({ "# button" }, vim.api.nvim_buf_get_lines(hidden, 0, -1, false))
    local notice
    for _, s in ipairs(sent) do
      notice = s.fields.notice and s or notice
    end
    assert.are.equal("room-b", notice.room)
    assert.are.equal("ok", notice.fields.noticeKind)
  end)
end)
