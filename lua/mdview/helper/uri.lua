---@module 'mdview.helper.uri'
--- Percent-encoding for the URLs of the relay and the preview tab.
---
--- Neovim 0.13 deprecated `vim.uri_encode` in favour of `vim.uri.encode`, which
--- 0.11 and 0.12 do not have, and it may change what the new one emits (the case
--- of the hex digits). This is the encoding of `vim.uri_encode`, byte for byte,
--- on every version. lib.nvim's `url_encode` is a different one: it writes upper
--- case digits and escapes more characters.

local M = {}

--- What passes through unescaped, as the inside of a negated character class.
---@type table<string, string>
local KEPT = {
  -- The unreserved characters of RFC 2396: everything that separates the parts
  -- of a URL is escaped, so this is the one for an arbitrary query value.
  rfc2396 = "A-Za-z0-9%-_.!~*'()",
  -- The characters of a path in RFC 3986: "/", ":", "&", "=" and "+" stay as they are.
  rfc3986 = "A-Za-z0-9%-._~!$&'()*+,;=:@/",
}

---@param char string
---@return string
local function escape(char)
  return ("%%%02x"):format(char:byte())
end

--- Percent-encode `str`.
---@param str string
---@param rfc? "rfc2396"|"rfc3986" What stays unescaped (default "rfc3986", as in Neovim).
---@return string
function M.encode(str, rfc)
  return (str:gsub("[^" .. KEPT[rfc or "rfc3986"] .. "]", escape))
end

return M
