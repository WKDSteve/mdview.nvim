-- With a tab open the poller's request is held by the relay: a few requests instead of one per tick, and a tick in the
-- preview still arrives at once. With the relay of this checkout, or without one with its stand-in
-- (TESTS/sheets/_relay.lua, `either`).
return {
  id = "mdview.long-wait",
  title = "mdview: with a tab open one request waits at the relay, a tick in the preview arrives at once",
  task = "mdview.nvim/relay-abfragen-kosten-auf-dem-editor-thread-minuten",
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
      local http = require("mdview.adapter.relay_http")
      local get = http.get_async
      _G.asked = 0
      http.get_async = function(url, ...)
        if url:find("/events?", 1, true) then
          _G.asked = _G.asked + 1
        end
        return get(url, ...)
      end]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    -- the tab is there: the next request is held. Once per tick it would be about 12 in 3 s.
    { lua = [[vim.wait(1500)
      _G.asked = 0
      vim.wait(3000)]], timeout = 15000 },
    { expect = [[_G.asked <= 1]], note = "the request stays open" },
    { expect = [[_G.browser_tick(3)]] },
    { wait = [[vim.api.nvim_buf_get_lines(0, 2, 3, false)[1] == "- [x] first task"]], timeout = 3000 },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  },
}
