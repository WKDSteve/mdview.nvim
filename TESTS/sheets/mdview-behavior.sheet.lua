-- `browser.behavior` with two documents, up to the opener (once a hand run). The browser is the recording
-- stand-in `mdview-sheet-browser` and an open tab is TESTS/sheets/tab_standin.mjs, joined to the room the opener's URL
-- names. With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- * "reuse": one tab; switching the buffer brings the other document into it
-- * "new_tab": each document gets a tab, once; its text goes to its own room
-- * "manual": a switch does nothing; `:MDView open` opens a tab for the document
-- Left by hand: that the user's browser really shows the tab in front, or behind Neovim (`browser.focus`).

local function session(behavior)
  return {
    {
      lua = ([[require("mdview.config.browser").defaults.behavior = "%s"; _G.calls = #_G.browser()]]):format(behavior),
      note = 'behavior = "' .. behavior .. '"',
    },
    { lua = [[_G.edit("doc.md")]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { wait = [[#_G.browser() == _G.calls + 1 and _G.opened() == _G.at("doc.md")]], timeout = 15000, note = "a tab" },
    { lua = [[_G.first = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.first.shows("text")]], timeout = 10000, note = "it shows doc.md" },
  }
end

local function stop()
  return {
    { lua = [[_G.first.job:kill(9); if _G.second then _G.second.job:kill(9); _G.second = nil end]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  }
end

local steps = {
  {
    lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
    _G.relay.setup({ either = true, files = { ["other.md"] = { "# Other", "", "other text" } } })]],
    timeout = 30000,
    note = "mdview with two documents",
  },
  { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
}
local function add(list)
  for i = 1, #list do
    steps[#steps + 1] = list[i]
  end
end

add(session("reuse"))
add({
  { lua = [[_G.edit("other.md")]], note = "switch to the other document" },
  { wait = [[_G.first.shows("other text")]], timeout = 10000, note = "the same tab shows it" },
  { wait = [[_G.first.doc() == _G.at("other.md")]], timeout = 5000, note = "and is told the document changed" },
  { keys = "Gonew line<Esc>", note = "type into it" },
  { wait = [[_G.first.shows("new line")]], timeout = 10000, note = "the edit reaches the tab" },
  { lua = [[vim.cmd("edit!"); _G.edit("doc.md")]], note = "undo it and go back" },
  { wait = [[_G.first.shows("text") and _G.first.doc() == _G.at("doc.md")]], timeout = 10000 },
  { expect = [[#_G.browser() == _G.calls + 1]], note = "the browser was started once" },
})
add(stop())

add(session("new_tab"))
add({
  { lua = [[_G.edit("other.md")]], note = "switch to the other document" },
  {
    wait = [[#_G.browser() == _G.calls + 2 and _G.opened() == _G.at("other.md")]],
    timeout = 15000,
    note = "a second tab, for other.md",
  },
  { lua = [[_G.second = _G.tab(_G.at("other.md"))]], timeout = 30000 },
  { wait = [[_G.second.shows("other text")]], timeout = 10000, note = "it shows other.md" },
  { expect = [[_G.first.shows("text") and not _G.first.shows("other text")]], note = "the first still doc.md" },
  { lua = [[_G.edit("doc.md")]] },
  { lua = [[_G.edit("other.md")]], note = "there and back" },
  { expect = [[_G.holds(500, "#_G.browser() == _G.calls + 2")]], note = "no further tab: both are open" },
})
add(stop())

add(session("manual"))
add({
  { lua = [[_G.edit("other.md")]], note = "switch to the other document" },
  {
    expect = "_G.holds(800, [[#_G.browser() == _G.calls + 1 and not _G.first.shows('other text')]])",
    note = "no tab, and the open one keeps doc.md",
  },
  { keys = ":MDView open<CR>" },
  {
    wait = [[#_G.browser() == _G.calls + 2 and _G.opened() == _G.at("other.md")]],
    timeout = 15000,
    note = "`:MDView open` opens a tab for it",
  },
})
add(stop())

return {
  id = "mdview.behavior",
  title = "mdview: behavior reuse, new_tab and manual with two documents, up to the opener",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_kind() ~= nil]],
      reason = "neither the relay of this checkout nor node for its stand-in",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
  },
  steps = steps,
}
