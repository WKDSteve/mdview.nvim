---@module 'tests.nvim.helpers.standin_sheet'
-- Whether a test sheet also runs without a built relay, with the stand-in (TESTS/sheets/relay_standin.mjs): its setup
-- says so (`either = true` or `standin = …`, see TESTS/sheets/_relay.lua). sheets_spec and sheets_standin_spec share
-- the sheets between them by this.

---@param s table a loaded sheet
---@return boolean
return function(s)
  for _, step in ipairs(s.steps or {}) do
    local lua = type(step.lua) == "string" and step.lua or ""
    if lua:find("either = true", 1, true) or lua:find("standin = ", 1, true) then
      return true
    end
  end
  return false
end
