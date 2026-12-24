-- `experimental.webtransport = true`, Neovim's half: the relay is asked for it, and the tab's URL names the transport and
-- the hash of the relay's certificate; the preview itself runs. With the relay of this checkout, or without one with its
-- stand-in (TESTS/sheets/_relay.lua, `either`), which prints a hash but has no HTTP/3.
-- That a page without WebTransport falls back to the WebSocket: TESTS/client/transportFactory.test.ts.
-- Left by hand: a browser that really speaks HTTP/3 to the real relay.
return {
  id = "mdview.webtransport",
  title = "mdview: webtransport asks the relay for it and gives the tab the certificate's hash",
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
      _G.relay.setup({ either = true, experimental = { webtransport = true } })]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000, note = "the preview starts" },
    {
      expect = [[(function()
        local url = table.concat(_G.browser()[1].argv, " ")
        local hash = url:match("&wtcerthash=(%x+)")
        return url:find("&transport=webtransport", 1, true) ~= nil and hash ~= nil and #hash == 64
          and hash == vim.g.mdview_wt_cert_hash
      end)()]],
      note = "the URL names the transport and the hash the relay printed",
    },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000, note = "a tab on the WebSocket gets the document" },
    { keys = "Gomore<Esc>" },
    { wait = [[_G.t.shows("more")]], timeout = 5000, note = "and edits" },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  },
}
