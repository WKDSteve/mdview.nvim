-- A buffer on a picture file shows the picture in the preview, and going back to Markdown shows the text again. The
-- pictures are loaded by a real browser from the real relay: an SVG (with a script and an external reference that must
-- stay dead in an <img>) and a PNG. The browser adapter is replaced by a recorder, as in mdview-tabs-page.
--   testing sheets step mdview.picture-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { open_mode = "default", behavior = "reuse" },
})
_G.opened = {}
require("mdview.adapter.browser").open = function(url)
  _G.opened[#_G.opened + 1] = url
  return { open_mode = "default" }, nil
end
vim.o.hidden = true
local dir = _G.fixture
vim.fn.writefile({ "# Text", "", "the document" }, dir .. "/doc.md")
vim.fn.writefile({
  '<svg xmlns="http://www.w3.org/2000/svg" width="80" height="40">',
  '<script>document.title = "ran"</script>',
  '<image href="http://127.0.0.1:9/never.png" width="10" height="10"/>',
  '<rect width="80" height="40" fill="green"/></svg>',
}, dir .. "/diagram.svg")
local png = vim.base64.decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxAADDAwMAB8EAgF+yP0eAAAAAElFTkSuQmCC"
)
local f = assert(io.open(dir .. "/pixel.png", "wb"))
f:write(png)
f:close()
_G.dir = dir
assert(_G.open_doc())]]

-- The picture of the image view, once loaded.
local function picture(name)
  return "(() => { const i = document.querySelector('#mdview-root .mdview-image-view img');"
    .. (" return !!i && i.alt === '%s' && i.complete && i.naturalWidth > 0; })()"):format(name)
end
local HEADING = "document.querySelector('#mdview-root h1')?.textContent.includes('Text')"
local function edit(name)
  return ("vim.cmd.edit(vim.fn.fnameescape(_G.dir .. '/%s')); return true"):format(name)
end

return {
  id = "mdview.picture-page",
  title = "mdview: entering a picture buffer shows the picture, going back shows the text",
  task = "mdview.nvim/bild-buffer-svg-png-jpg-gif-webp-in-der-browser-vorschau-als",
  engine = "multi",
  targets = {
    editor = { engine = "rpc", size = { rows = 30, cols = 120 } },
    page = { engine = "browser", size = { rows = 700, cols = 1000 } },
  },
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
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with doc.md, diagram.svg and pixel.png" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000, note = "the start opened the preview" },
    { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = HEADING, timeout = 15000 },
    { on = "editor", lua = edit("diagram.svg") },
    { on = "page", wait = picture("diagram.svg"), timeout = 10000, note = "the SVG is shown as a picture" },
    { on = "page", expect = "document.title !== 'ran' && !document.querySelector('#mdview-root svg')" },
    { on = "page", expect = "!document.querySelector('#mdview-root h1')", note = "the text is gone" },
    { on = "page", shot = "picture-svg" },
    -- A reload: the tab's room is still doc.md, the picture's marker comes before the ping that names it.
    { on = "page", open = "${link}" },
    { on = "page", wait = picture("diagram.svg"), timeout = 10000, note = "a reloaded tab shows the picture too" },
    { on = "editor", lua = edit("pixel.png") },
    { on = "page", wait = picture("pixel.png"), timeout = 10000, note = "the PNG is shown, not its bytes" },
    { on = "editor", lua = edit("doc.md") },
    { on = "page", wait = HEADING, timeout = 10000, note = "back on Markdown: the text again" },
    { on = "page", expect = "!document.querySelector('.mdview-image-view')" },
  },
}
