-- The tab an ended session left open is taken over by the next `:MDView start` (docs: `browser.reuse_orphan_tab`), up
-- to the URL the tab gets. That tab is TESTS/sheets/waiting_tab.mjs, which waits and decrypts as the page does; the
-- default browser's opener is a recording stand-in (Linux only, see mdview-open-default).
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- Not here: that the page itself waits and loads that URL (TESTS/client/orphan.test.ts, mdview.tabs-page).
return {
  id = "mdview.tab-takeover",
  title = "mdview: after stop and start the open tab is used again, and a new one opened only when there is none",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "xdg-open" },
  requires = {
    {
      lua = [[vim.fn.has("win32") == 0 and vim.fn.has("mac") == 0]],
      reason = "the OS opener of Windows and macOS cannot be replaced by a stand-in",
    },
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_kind() ~= nil]],
      reason = "neither the relay of this checkout nor node for its stand-in",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
  },
  steps = {
    {
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ either = true, browser = { open_mode = "default" } })
      _G.calls = function() return require("testing.fake_programs").read(vim.env.TESTING_FAKES, "xdg-open") end
      _G.token = function() return require("mdview.core.state").get_token() end]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.calls() == 1]], timeout = 15000, note = "the first start opens a tab" },
    { lua = [[_G.old = _G.token()]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
    { lua = [[_G.left = _G.left_tab(_G.port, _G.old)]], note = "the browser kept the tab: it waits" },
    { wait = [[_G.left.waiting]], timeout = 30000 },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.heard("reusing the open preview tab")]], timeout = 15000, note = "the second start takes it" },
    { wait = [[_G.left.query ~= nil]], timeout = 5000 },
    {
      expect = [[_G.token() ~= _G.old and _G.left.query:find("token=" .. _G.token(), 1, true) ~= nil
        and require("lib.nvim.uri").decode(_G.left.query:match("[?&]key=([^&]+)")) == _G.at("doc.md")]],
      note = "with the document and the token of the new session",
    },
    {
      lua = [[_G.t = _G.tab(require("lib.nvim.uri").decode(_G.left.query:match("[?&]key=([^&]+)")))]],
      timeout = 30000,
    },
    { wait = [[_G.t.shows("text")]], timeout = 10000, note = "that URL shows the document" },
    { expect = [[_G.holds(1500, "#_G.calls() == 1")]], timeout = 5000, note = "no second tab was opened" },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },

    { keys = ":MDView start<CR>", note = "now no tab is left" },
    { wait = [[_G.relay_ready() and #_G.calls() == 2]], timeout = 15000, note = "so one is opened" },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
  },
}
