---@module 'tests.nvim.helpers.standin_sheet'
-- Which spec file runs a test sheet that also runs without a built relay, with the stand-in
-- (TESTS/sheets/relay_standin.mjs): its setup says so (`either = true` or `standin = …`, see TESTS/sheets/_relay.lua).
-- Each of them starts a relay, and the time limit of a spec file (.testing.lua, `timeouts.file_ms`) holds per file, so
-- three files share them: sheets_standin_relay_spec, sheets_standin_editor_spec, and sheets_standin_spec with every
-- sheet not named here -- a new one runs there without a line in this file. sheets_spec runs the sheets for which this
-- returns nil.

---@type table<string, "relay"|"editor">
local GROUP = {
  -- the life of the relay and of its tab
  ["mdview.relay-exit"] = "relay",
  ["mdview.relay-silent"] = "relay",
  ["mdview.relay-trouble"] = "relay",
  ["mdview.shared-relay-crash"] = "relay",
  ["mdview.tab-takeover"] = "relay",
  -- what the editor shows besides a Markdown document
  ["mdview.any-file"] = "editor",
  ["mdview.any-file-off"] = "editor",
  ["mdview.keycast-scope"] = "editor",
  ["mdview.keycast-secrets"] = "editor",
  ["mdview.spotlight-commands"] = "editor",
  ["mdview.without-spotlight"] = "editor",
}

---@param s table a loaded sheet
---@return "relay"|"editor"|"rest"|nil group nil: not a sheet for the stand-in
return function(s)
  for _, step in ipairs(s.steps or {}) do
    local lua = type(step.lua) == "string" and step.lua or ""
    if lua:find("either = true", 1, true) or lua:find("standin = ", 1, true) then
      return GROUP[s.id] or "rest"
    end
  end
  return nil
end
