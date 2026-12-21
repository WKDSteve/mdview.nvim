---@module 'mdview.helper.previewable'
--- Shared "is this buffer something mdview should preview" gate, used by every
--- autocmd that drives the preview (BufEnter snapshot, live push, breadcrumbs,
--- scroll sync, buffer switch). Centralized here because widening
--- `ft_pattern` to `{"*"}` (see mdview.config.merge, the `any_file` key)
--- makes Neovim's own glob matching fire for every named buffer — this is
--- what keeps terminal/help/quickfix/scratch buffers out; without it that
--- exclusion was previously just an accidental side effect of the
--- Markdown-only `ft_pattern` default.

local api = vim.api
local safe_buf_get_option = require("mdview.helper.safe_buf_get_option")

local M = {}

--- Whether `bufnr` is a buffer mdview should preview.
---@param bufnr integer
---@return boolean
function M.is(bufnr)
  -- A generated view (core/generated) is previewable by registration, whatever
  -- its buftype: its owner asked for it, and the text comes from its renderer.
  if require("mdview.core.generated").is(bufnr) then
    return true
  end
  local defaults = require("mdview.config").defaults

  local ok_bt, buftype = pcall(safe_buf_get_option, bufnr, "buftype")
  buftype = ok_bt and buftype or ""
  if buftype ~= "" then
    -- excludes terminal, help, quickfix, nofile/scratch, prompt, …
    return false
  end

  local ok_name, name = pcall(api.nvim_buf_get_name, bufnr)
  name = ok_name and name or ""
  if name == "" or name == defaults.log_buffer_name then
    return false
  end

  -- A picture file is shown as the picture (mdview.helper.image_file), so its
  -- filetype and 'binary' do not matter.
  if require("mdview.helper.image_file").is_file(name) then
    return true
  end

  local ok_bin, binary = pcall(safe_buf_get_option, bufnr, "binary")
  if ok_bin and binary then
    return false
  end

  if defaults.any_file == true then
    return true
  end

  local ok_ft, ft = pcall(safe_buf_get_option, bufnr, "filetype")
  ft = ok_ft and ft or ""
  return ft == "markdown" or ft == "md"
end

--- Whether the preview of `bufnr` is the picture its file holds.
---@param bufnr integer
---@return boolean
function M.is_image(bufnr)
  if require("mdview.core.generated").is(bufnr) then
    return false
  end
  return M.is(bufnr) and require("mdview.helper.image_file").is_file(api.nvim_buf_get_name(bufnr))
end

--- Whether the preview of `bufnr` is its own text, line for line: what scroll and
--- selection sync, breadcrumbs and the browser write-back rely on. False for a
--- generated view, whose lines are not the lines on screen.
---@param bufnr integer
---@return boolean
function M.mirrors_source(bufnr)
  return M.is(bufnr) and not require("mdview.core.generated").is(bufnr) and not M.is_image(bufnr)
end

return M
