---@module 'mdview.helper.redact'
--- Takes session tokens out of text that is meant to be handed on. Whoever has
--- the token can read and drive the preview as long as its relay runs.

local uri = require("mdview.helper.uri")

local M = {}

M.PLACEHOLDER = "<redacted>"

--- Every token this Neovim used: the log still names those of ended sessions.
---@type table<string, boolean>
local known = {}

---@param token string|nil
---@return nil
function M.know(token)
  if type(token) == "string" and token ~= "" then
    known[token] = true
  end
end

--- What a token not in `known` (one of another instance's relay, say) stands
--- behind: `token=x`, `"token": "x"`, `token%3Dx`, `--token x`, `Bearer x`.
local BEHIND = {
  "([Tt][Oo][Kk][Ee][Nn][\"']?%s*[=:]%s*[\"']?)[^%s\"'&,;}]+",
  "([Tt][Oo][Kk][Ee][Nn]%%3[Dd])[^%s\"'&%%]+",
  "(%-%-token[\"']?,?%s+[\"']?)[^%s\"',]+",
  "([Bb][Ee][Aa][Rr][Ee][Rr]%s+)[^%s\"',]+",
}

---@param text string
---@return string
function M.text(text)
  local spellings = {}
  for token in pairs(known) do
    for _, s in ipairs({ token, uri.encode(token), uri.encode(token, "rfc2396") }) do
      spellings[#spellings + 1] = s
    end
  end
  -- The longest first: one may be a part of another.
  table.sort(spellings, function(a, b)
    return #a > #b
  end)
  for _, s in ipairs(spellings) do
    text = text:gsub(vim.pesc(s), M.PLACEHOLDER)
  end
  for _, pattern in ipairs(BEHIND) do
    text = text:gsub(pattern, "%1" .. M.PLACEHOLDER)
  end
  return text
end

return M
