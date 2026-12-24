---@module 'mdview.helper.gen_token'
-- Generates a per-session token shared between the spawned mdview-server
-- process and the browser tab it opens, so the relay can reject connections
-- from any other local process or page (DNS-rebinding / stray localhost
-- clients). Not a long-lived credential — regenerated on every server start.
--
-- The bytes come from the system's random source. `math.random` is no
-- substitute, not even when that source fails: whoever knows about when the
-- session started could work the token out. A failure is the caller's to report.

-- The fallback keeps it loading on a Neovim without vim.uv.
local uv = vim.uv or vim.loop

--- As many as the relay takes for a token it makes itself (relay.GenerateToken).
local BYTES = 32

---@return string|nil token # 64 lower case hex digits; nil when the system gave no random bytes
---@return string|nil err
return function()
  local ok, bytes, err = pcall(uv.random, BYTES)
  if not ok or type(bytes) ~= "string" or #bytes ~= BYTES then
    local why = not ok and bytes or err or "no random bytes"
    return nil, "no session token, the system's random source failed: " .. tostring(why)
  end
  return (bytes:gsub(".", function(char)
    return ("%02x"):format(char:byte())
  end))
end
