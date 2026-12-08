-- A command given right after :MDView start, before the page is connected, applies once it is (task
-- mdview.nvim/befehl-vor-dem-verbinden-des-tabs-geht-verloren-z-b-edit-on): the relay keeps no controls, so the
-- plugin sends them again when the relay reports the tab. Real relay and client of this checkout; the page opens the
-- URL mdview gave the browser (built before `edit on`) only after the command.
--   testing sheets step mdview.control-before-connect-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client" })
vim.fn.writefile({ "# Doc", "", "a paragraph to edit" }, _G.fixture .. "/doc.md")
assert(_G.open_doc())]]

local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

return {
  id = "mdview.control-before-connect-page",
  title = "mdview: edit on before the page is connected applies once it is",
  task = "mdview.nvim/befehl-vor-dem-verbinden-des-tabs-geht-verloren-z-b-edit-on",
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
    { on = "editor", lua = SETUP, timeout = 30000 },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[#_G.browser() == 1]], timeout = 20000, note = "the browser got its URL" },
    { on = "editor", lua = LINK, as = "link" },
    { on = "editor", keys = ":MDView edit on<CR>", note = "no page is connected yet" },
    { on = "page", open = "${link}" },
    {
      on = "page",
      wait = "(p => !!p && (p.click(), "
        .. "!!document.querySelector('.mdview-block-editor')))(document.querySelector('#mdview-root p'))",
      timeout = 15000,
      note = "a click opens the block editor",
    },
  },
}
