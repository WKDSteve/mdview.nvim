-- The default, without `any_file` (case 5 of the any_file check): a Markdown file is followed as
-- ever, a source file is not. With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua,
-- `either`); the tab is TESTS/sheets/tab_standin.mjs. The page's half (Markdown renderer, exact scroll, cursor bar):
-- mdview-cursor-band-page.
return {
  id = "mdview.any-file-off",
  title = "mdview: without any_file a source file is not followed, and Markdown is as before",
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
  steps = {
    {
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ either = true })
      _G.sample = function(name) return vim.fs.normalize(vim.uv.fs_realpath("TESTS/any_file/" .. name)) end
      _G.open_sample = function(name) vim.cmd.edit(vim.fn.fnameescape(_G.sample(name))) end]],
      timeout = 30000,
      note = "mdview with its defaults",
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { lua = [[_G.open_sample("control.md")]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { wait = [[#_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.sample("control.md"))]], timeout = 30000 },
    { wait = [[_G.t.count() > 0]], timeout = 10000, note = "the tab shows control.md" },
    { keys = "10G" },
    { wait = [[_G.t.line() == 10]], timeout = 5000, note = "and follows the cursor" },
    { keys = "Gotyped here<Esc>" },
    { wait = [[_G.t.shows("typed here")]], timeout = 5000, note = "and an edit" },
    { keys = "u" },
    { wait = [[not _G.t.shows("typed here")]], timeout = 5000 },
    { expect = [[_G.quiet(_G.t)]], timeout = 8000 },
    { lua = [[_G.before = _G.t.heard(); _G.open_sample("sample.lua")]], note = "switch to a Lua file" },
    { keys = "35Go-- a probe<Esc>gg", note = "type into it and move" },
    { expect = [[_G.holds(1000, "_G.t.heard() == _G.before")]], timeout = 5000, note = "the tab gets nothing of it" },
    { lua = [[vim.cmd("edit!"); _G.open_sample("control.md")]] },
    { keys = "Goback again<Esc>" },
    { wait = [[_G.t.shows("back again")]], timeout = 5000, note = "back in the Markdown file it follows again" },
    { keys = "u" },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  },
}
