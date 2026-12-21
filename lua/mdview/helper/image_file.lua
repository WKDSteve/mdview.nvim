---@module 'mdview.helper.image_file'
--- Picture files. A buffer on one of them is shown in the preview as the picture
--- itself, never as its bytes: what is pushed is a short marker, and the browser
--- loads the file through the relay's `/asset` route (src/client/render/imageView.ts).

local M = {}

--- The extensions the relay's `/asset` route serves (native/server assetExts).
local EXTENSIONS = { "png", "jpg", "jpeg", "gif", "webp", "bmp", "svg" }

local KNOWN = {}
for _, ext in ipairs(EXTENSIONS) do
  KNOWN[ext] = true
end

--- Whether `name` is the name of a picture file.
---@param name string
---@return boolean
function M.is_name(name)
  local ext = name:match("%.([^./\\]+)$")
  return ext ~= nil and KNOWN[ext:lower()] == true
end

--- Whether `name` is a picture file the preview shows as one: it exists (a new,
--- not yet written one is ordinary text until it does) and the client bundle in
--- use knows how (core/features `picture_buffers`).
---@param name string
---@return boolean
function M.is_file(name)
  if not M.is_name(name) then
    return false
  end
  local stat = vim.uv.fs_stat(name)
  return stat ~= nil
    and stat.type == "file"
    and require("mdview.core.features").available("picture_buffers")
    and require("mdview.adapter.shared_relay").shows_pictures()
end

--- The "content" of a picture: a marker that changes when the file does, so the
--- tab loads it again instead of showing its cached copy.
---@param name string
---@return string[] lines
function M.lines(name)
  local stat = vim.uv.fs_stat(name)
  if not stat then
    return { "mdview-image:0" }
  end
  return { ("mdview-image:%d-%d-%d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size) }
end

--- `ft_pattern` widened to the picture files, for the autocmds that have to see
--- them. A pattern of `*` already does.
---@param ft_pattern string[]
---@return string[]
function M.with_patterns(ft_pattern)
  local out = {}
  for _, pattern in ipairs(ft_pattern) do
    if pattern == "*" then
      return ft_pattern
    end
    out[#out + 1] = pattern
  end
  for _, ext in ipairs(EXTENSIONS) do
    -- Autocmd patterns are case sensitive on Linux and macOS.
    out[#out + 1] = "*." .. ext:gsub("%a", function(c)
      return "[" .. c .. c:upper() .. "]"
    end)
  end
  return out
end

return M
