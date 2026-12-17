---@module 'tests.nvim.target_win_spec'
-- The window a request from the preview shows its file in (core/target_win):
-- an editor window, never a pinned file tree.

---@diagnostic disable: undefined-global, duplicate-set-field

local target_win = require("mdview.core.target_win")

describe("target window", function()
  local bufs_before, home

  before_each(function()
    home = vim.api.nvim_get_current_win()
    bufs_before = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      bufs_before[b] = true
    end
  end)

  after_each(function()
    -- `:only` leaves a pinned window open.
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if win ~= home then
        pcall(function()
          vim.wo[win].winfixbuf = false
          vim.api.nvim_win_close(win, true)
        end)
      end
    end
    pcall(vim.api.nvim_set_current_win, home)
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not bufs_before[b] then
        pcall(vim.api.nvim_buf_delete, b, { force = true })
      end
    end
  end)

  it("is the current window when that one can show a file", function()
    assert.are.equal(vim.api.nvim_get_current_win(), target_win.find())
  end)

  it("skips a pinned window and one with a special buffer", function()
    local editor = vim.api.nvim_get_current_win()
    vim.cmd("topleft vertical new")
    local tree = vim.api.nvim_get_current_win()
    vim.wo[tree].winfixbuf = true
    assert.is_false(target_win.is_editor(tree))
    assert.are.equal(editor, target_win.find())
    vim.wo[tree].winfixbuf = false
    vim.bo.buftype = "nofile"
    assert.is_false(target_win.is_editor(tree))
    assert.are.equal(editor, target_win.find())
  end)

  it("skips a floating window", function()
    local editor = vim.api.nvim_get_current_win()
    local float = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true, {
      relative = "editor",
      row = 1,
      col = 1,
      width = 10,
      height = 3,
    })
    assert.is_false(target_win.is_editor(float))
    assert.are.equal(editor, target_win.find())
    vim.api.nvim_win_close(float, true)
  end)

  it("makes a new window when only a pinned one exists, and does not pin it", function()
    local tree = vim.api.nvim_get_current_win()
    vim.wo[tree].winfixbuf = true
    assert.is_nil(target_win.find())
    local win = target_win.focus()
    assert.are_not.equal(tree, win)
    assert.are.equal(win, vim.api.nvim_get_current_win())
    assert.is_false(vim.wo[win].winfixbuf)
    assert.is_true(target_win.is_editor(win))
    vim.wo[tree].winfixbuf = false
  end)
end)
