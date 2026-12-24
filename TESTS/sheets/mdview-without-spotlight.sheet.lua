-- Without spotlight.nvim (once a hand run): the preview works, nothing is sent for the
-- mirror, `:MDView spotlight on` says why, and `:checkhealth mdview` calls it an optional companion. With the relay of
-- this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
return {
  id = "mdview.without-spotlight",
  title = "mdview: everything works without spotlight.nvim, and the health report says it is optional",
  task = "mdview.nvim/spotlight-mirror-live-check",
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
      lua = [[assert(not pcall(require, "spotlight"), "spotlight.nvim is on the runtimepath")
      _G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ either = true })]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { keys = "Gomore<Esc>:set background=light<CR>:colorscheme shine<CR>" },
    { wait = [[_G.t.shows("more")]], timeout = 10000, note = "the preview runs" },
    { expect = [[_G.holds(400, "_G.t.last(7) == nil and vim.v.errmsg == ''")]], note = "no mirror, no error" },
    { keys = ":MDView spotlight on<CR>" },
    { expect = [[_G.heard("spotlight.nvim not found: nothing to mirror")]] },
    { keys = ":checkhealth mdview<CR>", timeout = 60000 },
    { wait = [[_G.buf_has("spotlight.nvim not installed (optional companion")]], timeout = 30000 },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  },
}
