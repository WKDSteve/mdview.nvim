-- The focus zoom in a real page: the block under the Neovim cursor is the magnified one and it follows.
--   testing sheets step mdview.magnifier-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client" })
vim.fn.writefile({ "# Zoom", "", "first paragraph", "", "second paragraph" }, _G.fixture .. "/doc.md")
assert(_G.open_doc())]]

local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

return {
  id = "mdview.magnifier-page",
  title = "mdview: the focus zoom follows the cursor in the page",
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
    { on = "editor", lua = [[assert(require("mdview").open())]], timeout = 30000 },
    { on = "editor", wait = [[#_G.browser() >= 1]], timeout = 10000 },
    { on = "editor", lua = LINK, as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = "!!document.querySelector('#mdview-root h1')", timeout = 15000 },
    { on = "editor", keys = ":MDView overlay magnifier on<CR>" },
    { on = "editor", keys = "3G" },
    {
      on = "page",
      wait = "document.querySelectorAll('.mdview-magnified').length === 1 && "
        .. "document.querySelector('.mdview-magnified').textContent.includes('first paragraph')",
      timeout = 10000,
      note = "the block under the cursor is magnified",
    },
    { on = "editor", keys = "5G" },
    {
      on = "page",
      wait = "document.querySelectorAll('.mdview-magnified').length === 1 && "
        .. "document.querySelector('.mdview-magnified').textContent.includes('second paragraph')",
      timeout = 10000,
      note = "and the zoom follows the cursor",
    },
    { on = "editor", keys = ":MDView overlay magnifier off<CR>" },
    { on = "page", wait = "!document.querySelector('.mdview-magnified')", timeout = 10000 },
    { on = "page", shot = "magnifier" },
  },
}
