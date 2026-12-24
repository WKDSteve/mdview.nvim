-- a relay that ends at once is reported, opens no tab, and leaves no session. Always with the stand-in relay
-- (TESTS/sheets/relay_standin.mjs, mode "exit": it ends at once with code 1): the real one does not do that
-- on demand. So this shows Neovim's side; it says nothing about the relay.
return {
  id = "mdview.relay-exit",
  title = "mdview: a relay that ends at once is reported, opens no tab, and leaves no session",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = { { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the stand-in relay" } },
  steps = {
    {
      -- The limit is as long as the wait for the end of the relay below: node can take seconds to start on a busy
      -- machine, and until it has ended "did not respond" is true.
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ standin = "exit", config = { transport = { health_timeout_ms = 8000 } } })]],
      timeout = 30000,
    },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.heard("server exited (code=1)")]], timeout = 8000, note = "the user is told" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000, note = "no session is left" },
    { expect = [[_G.holds(1000, "#_G.browser() == 0")]], note = "no tab on a dead server" },
    {
      -- longer than the limit, which began before the end of the relay: a wait that goes on would report by then
      expect = [[_G.holds(9000, "not _G.heard('did not respond within')")]],
      timeout = 15000,
      note = "and no second message about the wait",
    },
    { keys = "Gomore<Esc>:write<CR>" },
    { expect = [[_G.holds(300, "vim.v.errmsg == ''")]], note = "the editor goes on" },
  },
}
