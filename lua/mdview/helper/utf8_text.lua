---@module 'mdview.helper.utf8_text'
--- Text for the preview has to be valid UTF-8: the relay hands it to the tab as a
--- WebSocket text frame, and a browser closes the connection on one that is not.
--- File names and files on disk can hold any bytes.

local M = {}

---@param s string
---@return boolean
function M.is_valid(s)
  -- vim.fn.json_encode refuses invalid UTF-8 (vim.json.encode lets it through).
  return (pcall(vim.fn.json_encode, s))
end

--- `s`, with what is not UTF-8 in it read as latin1 (the last of the default
--- 'fileencodings', so what Neovim shows for such a file).
---@param s string
---@return string
function M.repair(s)
  if M.is_valid(s) then
    return s
  end
  return (
    s:gsub("[\128-\255]+", function(run)
      if M.is_valid(run) then
        return run
      end
      return (
        run:gsub(".", function(c)
          local b = c:byte()
          return string.char(b < 192 and 194 or 195, b < 192 and b or b - 64)
        end)
      )
    end)
  )
end

return M
