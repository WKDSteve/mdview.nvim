-- a relay that never answers is reported, opens no tab, and stop ends it. Always with the stand-in relay
-- (TESTS/sheets/relay_standin.mjs, mode "silent": it listens and prints its port, but answers no request): the real one does not do that
-- on demand. So this shows Neovim's side; it says nothing about the relay.
return {
  id = "mdview.relay-silent",
  title = "mdview: a relay that never answers is reported, opens no tab, and stop ends it",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = { { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the stand-in relay" } },
  steps = {
    {
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ standin = "silent", config = { transport = { health_timeout_ms = 1500 } } })]],
      timeout = 30000,
    },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    {
      wait = [[_G.heard("[mdview] relay did not respond within 1500ms")]],
      timeout = 8000,
      note = "after the limit the user is told, and what to do",
    },
    { expect = [[_G.heard(":MDView open") and #_G.browser() == 0]], note = "no tab on a dead server" },
    -- on a busy machine node can take longer to start than the limit
    { wait = [[_G.listening(_G.port)]], timeout = 8000, note = "the relay runs" },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000, note = "stop ends it all the same" },
  },
}
