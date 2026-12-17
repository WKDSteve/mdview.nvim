---@module 'mdview.core.target_win'
-- The window a request from the preview ("Open…", a click in the buffer or
-- group bar, a new buffer) shows its file in.
--
-- The current window is not always one that can show a file: with a file tree
-- focused it is the tree, whose buffer is pinned ('winfixbuf'), and `:edit`
-- there fails with E1513. This picks an editor window instead: the current one
-- if it is one, else the window last used, else any other in the tab, else a new
-- one next to the others. A window is an editor window if it is not floating, not
-- pinned and holds an ordinary buffer ('buftype' empty): trees, quickfix lists
-- and terminals are not.

local api = vim.api

local M = {}

--- Can `win` show another file?
---@param win integer
---@return boolean
function M.is_editor(win)
  if not api.nvim_win_is_valid(win) then
    return false
  end
  if api.nvim_win_get_config(win).relative ~= "" then
    return false
  end
  if vim.wo[win].winfixbuf then
    return false
  end
  return vim.bo[api.nvim_win_get_buf(win)].buftype == ""
end

--- The window to show a file in, without changing anything: the current one if
--- it is an editor window, else the one last used, else the first other editor
--- window of the tab (nil: there is none).
---@return integer|nil
function M.find()
  local current = api.nvim_get_current_win()
  if M.is_editor(current) then
    return current
  end
  local previous = vim.fn.win_getid(vim.fn.winnr("#"))
  if previous ~= 0 and M.is_editor(previous) then
    return previous
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if M.is_editor(win) then
      return win
    end
  end
  return nil
end

--- Make an editor window the current one, and say which it is: an existing one
--- (`find`), else a new window next to the current one.
---@return integer win
function M.focus()
  local win = M.find()
  if win then
    api.nvim_set_current_win(win)
    return win
  end
  -- Only pinned or special windows: a new one to the right, which must not
  -- inherit the pin it was split from.
  vim.cmd("rightbelow vertical new")
  win = api.nvim_get_current_win()
  vim.wo[win].winfixbuf = false
  return win
end

return M
