-- Images in a real page (task mdview.nvim/bilder-lightbox-button-und-inline-option): the editor child runs mdview with
-- the relay and the client bundle of this checkout, a real Chromium opens a document with a picture whose name has a
-- space and an umlaut, one with an absolute path, one that is missing and a linked one; the sheet checks that they
-- load, opens the lightbox and switches the three modes from Neovim.
--   testing sheets step mdview.images-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client" })
-- A 1x1 PNG.
local png = vim.base64.decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
)
for _, name in ipairs({ "my pic ü.png", "abs.png" }) do
  local fd = assert(io.open(_G.fixture .. "/" .. name, "wb"))
  fd:write(png)
  fd:close()
end
local abs = (vim.fn.fnamemodify(_G.fixture, ":p"):gsub("\\", "/"):gsub("/$", "")) .. "/abs.png"
-- Larger than the page in both directions, so that "fit" and "1:1" differ.
vim.fn.writefile({
  '<svg xmlns="http://www.w3.org/2000/svg" width="3000" height="2000"><rect width="3000" height="2000"/></svg>',
}, _G.fixture .. "/big.svg")
vim.fn.writefile({
  "# Images", "",
  "![spaced](<my pic ü.png>)", "",
  "![absolute](<" .. abs .. ">)", "",
  "![gone](missing.png)", "",
  "[![linked](abs.png)](#images)", "",
  "![big](big.svg)",
}, _G.fixture .. "/doc.md")
assert(_G.open_doc())]]

local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

local function img(alt)
  return ("document.querySelector('#mdview-root img[alt=\"%s\"]')"):format(alt)
end
local function loaded(alt)
  return ("%s?.complete && %s.naturalWidth === 1"):format(img(alt), img(alt))
end
local DIALOG = "document.querySelector('dialog.mdview-lightbox')"
local SHOWN = DIALOG .. ".querySelector('img')"
local OPEN_BIG = "document.querySelector('[aria-label=\"Enlarge big\"]').click()"
local FITS = ("%s.open && %s.naturalWidth === 3000 && %s.getBoundingClientRect().width <= innerWidth"):format(
  DIALOG,
  SHOWN,
  SHOWN
)

return {
  id = "mdview.images-page",
  title = "mdview: local pictures load, open in a lightbox and follow :MDView images",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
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
    { on = "page", wait = loaded("spaced"), timeout = 15000, note = "a name with a space and an umlaut loads" },
    { on = "page", wait = loaded("absolute"), timeout = 5000, note = "an absolute path in the folder loads" },
    {
      on = "page",
      wait = "document.querySelector('.mdview-img-error')?.textContent === 'Image could not be loaded: missing.png'",
      timeout = 5000,
      note = "a missing file says so",
    },
    {
      on = "page",
      expect = "(document.querySelector('[aria-label=\"Enlarge spaced\"]').click(), " .. DIALOG .. ".open)",
      note = "the symbol opens the lightbox",
    },
    {
      on = "page",
      expect = "(" .. DIALOG .. ".querySelector('[aria-label=\"Close\"]').click(), !" .. DIALOG .. ".open)",
    },
    { on = "page", expect = "(" .. OPEN_BIG .. ", true)" },
    { on = "page", wait = FITS, timeout = 5000, note = "a large picture is fitted into the page" },
    {
      on = "page",
      expect = "("
        .. DIALOG
        .. ".querySelector('[aria-label=\"Original size\"]').click(), "
        .. SHOWN
        .. ".getBoundingClientRect().width === 3000 && "
        .. SHOWN
        .. ".getBoundingClientRect().height === 2000)",
      note = "1:1 shows it at its own size",
    },
    { on = "page", press = "Escape" },
    { on = "page", wait = "!" .. DIALOG .. ".open", timeout = 5000, note = "Escape closes" },
    { on = "page", expect = "(" .. OPEN_BIG .. ", true)" },
    { on = "page", wait = FITS, timeout = 5000, note = "opened again it is fitted again" },
    {
      on = "page",
      -- the point beside the picture is hit-tested, as a pointer there would be
      expect = "(document.elementFromPoint(5, innerHeight - 5).click(), !" .. DIALOG .. ".open)",
      note = "a click beside the picture closes",
    },
    {
      on = "page",
      expect = "!document.querySelector('[aria-label=\"Enlarge linked\"]').closest('a') && !!"
        .. img("linked")
        .. ".closest('a')",
      note = "a linked picture keeps its link, the symbol sits outside it",
    },
    { on = "editor", keys = ":MDView images collapsed<CR>" },
    {
      on = "page",
      wait = "!!document.querySelector('[aria-label=\"Show spaced\"]') && !" .. img("spaced") .. ".hasAttribute('src')",
      timeout = 10000,
      note = "collapsed: no picture is loaded",
    },
    {
      on = "page",
      expect = "(document.querySelector('[aria-label=\"Show spaced\"]').click(), " .. DIALOG .. ".open)",
    },
    {
      on = "page",
      wait = DIALOG .. ".querySelector('img').naturalWidth === 1",
      timeout = 5000,
      note = "it loads in the lightbox",
    },
    { on = "editor", keys = ":MDView images off<CR>" },
    {
      on = "page",
      wait = "!document.querySelector('.mdview-img-button') && document.querySelectorAll('.mdview-img-label').length === 5",
      timeout = 10000,
      note = "off: alt texts only",
    },
    { on = "page", open = "${link}", note = "load the page again" },
    {
      on = "page",
      wait = "document.querySelectorAll('.mdview-img-label').length === 5",
      timeout = 15000,
      note = "the tab keeps the choice",
    },
  },
}
