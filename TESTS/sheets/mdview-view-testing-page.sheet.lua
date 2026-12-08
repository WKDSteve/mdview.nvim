-- :MDView view testing in a real page: a click on a failure opens its file, `r` renders the view again.
-- The recorded run is a stand-in for testing.state, so the page does not depend on this machine's runs.
--   testing sheets step mdview.view-testing-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client" })
assert(_G.open_doc())
vim.fn.writefile({ "-- one", "-- two", "-- three" }, _G.fixture .. "/a_spec.lua")
_G.failure = "adds wrong"
package.loaded["testing.state"] = {
  load = function()
    return { cases = { { id = "1", file = _G.fixture .. "/a_spec.lua", line = 2, status = "fail", name = _G.failure } } }
  end,
  snapshot = function()
    return { run = "r1", ts = 0, partial = false, cases = 1, failed = 1, stale = 0, summary = { fail = 1 } }
  end,
}]]

local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url and url:find("key=mdview", 1, true) then return url end
  end
end]]

return {
  id = "mdview.view-testing-page",
  title = "mdview: the testing view opens a clicked failure and renders again on r",
  task = "mdview.nvim/blaetter-fuer-fokus-zoom-erzeugte-ansichten-und-dunkle",
  engine = "multi",
  targets = {
    editor = { engine = "rpc", size = { rows = 30, cols = 120 } },
    page = { engine = "browser", size = { rows = 700, cols = 1000 } },
  },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_binary() ~= nil]],
      reason = "the relay of this checkout is not built (node scripts/build-go.mjs)",
    },
    {
      lua = [[vim.uv.fs_stat(vim.fn.getcwd() .. "/dist/client/index.html") ~= nil]],
      reason = "the client of this checkout is not built (npm run build)",
    },
  },
  steps = {
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with the relay and the client of this checkout" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", keys = ":MDView view testing<CR>" },
    { on = "editor", lua = [[_G.view_win = vim.api.nvim_get_current_win()]] },
    { on = "editor", wait = [[#_G.browser() >= 2]], timeout = 10000, note = "the view has its tab" },
    { on = "editor", lua = LINK, as = "link" },
    { on = "page", open = "${link}" },
    {
      on = "page",
      wait = "document.querySelector('#mdview-root')?.textContent.includes('adds wrong')",
      timeout = 15000,
      note = "the view shows the failure",
    },
    { on = "page", click = "#mdview-root a[href='case/1']" },
    {
      on = "editor",
      wait = [[vim.api.nvim_buf_get_name(0):match("a_spec%.lua$") ~= nil and vim.api.nvim_win_get_cursor(0)[1] == 2]],
      timeout = 10000,
      note = "the click opens the file at the line",
    },
    { on = "editor", lua = [[vim.wait(1500)]], note = "time for a push to reach the page" },
    {
      on = "page",
      wait = "document.querySelector('#mdview-root')?.textContent.includes('adds wrong')",
      timeout = 2000,
      note = "the tab of the view still shows the view (a Lua file has no preview)",
    },
    { on = "editor", lua = [[_G.failure = "subtracts wrong"
      vim.api.nvim_set_current_win(_G.view_win)]] },
    { on = "editor", keys = "r" },
    {
      on = "page",
      wait = "document.querySelector('#mdview-root')?.textContent.includes('subtracts wrong')",
      timeout = 10000,
      note = "r renders the view again",
    },
    { on = "page", shot = "view-testing" },
  },
}
