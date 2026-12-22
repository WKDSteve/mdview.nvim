-- Closing the last document takes its text off a real page: the preview says that no document is open, also after a
-- reload, and shows the file again when it is opened again. Another document in its place is shown as before.
-- The browser adapter is replaced by a recorder, as in mdview-tabs-page.
--   testing sheets step mdview.closed-document-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { open_mode = "default", behavior = "reuse", group_bar = true },
})
_G.opened = {}
require("mdview.adapter.browser").open = function(url)
  _G.opened[#_G.opened + 1] = url
  return { open_mode = "default" }, nil
end
vim.o.hidden = true
local dir = _G.fixture
vim.fn.writefile({ "# Second" }, dir .. "/second.md")
vim.fn.writefile(
  { '<svg xmlns="http://www.w3.org/2000/svg" width="80" height="40"><rect width="80" height="40"/></svg>' },
  dir .. "/diagram.svg"
)
function _G.edit(name)
  vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/" .. name))
  return true
end
assert(_G.open_doc())]]

local ROOT = "document.querySelector('#mdview-root')"
local HEADING = ROOT .. ".querySelector('h1')?.textContent"
local NOTHING = "(t => t.includes('No document is open in Neovim.') && !t.includes('Alpha'))("
  .. ROOT
  .. ".textContent)"
local CLOSER = "[...document.querySelectorAll('#mdview-groupbar .mdview-bufitem')]"
  .. ".find(i => i.textContent.includes('doc.md'))?.querySelector('.mdview-tab-close')"
local PICTURE = "!!" .. ROOT .. ".querySelector('.mdview-image-view img')"

return {
  id = "mdview.closed-document-page",
  title = "mdview: closing the last document takes its text off the page",
  task = "mdview.nvim/closing-the-last-buffer-leaves-its-text-in-the-preview",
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
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with doc.md, second.md and diagram.svg" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000, note = "the start opened the preview" },
    { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = HEADING .. "?.includes('Alpha')", timeout = 15000 },

    -- The last one: closed by command.
    { on = "editor", keys = ":bdelete<CR>" },
    { on = "page", wait = NOTHING, timeout = 5000, note = "the text is gone, the page says so" },
    { on = "page", expect = "!" .. ROOT .. ".querySelector('h1, input')" },
    { on = "page", shot = "no-document" },
    { on = "page", open = "${link}" },
    { on = "page", wait = NOTHING, timeout = 15000, note = "a reloaded tab does not bring it back" },

    -- Opened again, then another one in its place.
    { on = "editor", lua = [[return _G.edit("doc.md")]] },
    { on = "page", wait = HEADING .. "?.includes('Alpha')", timeout = 5000, note = "opened again: shown again" },
    { on = "editor", lua = [[return _G.edit("second.md")]] },
    { on = "page", wait = HEADING .. "?.includes('Second')", timeout = 5000 },
    { on = "editor", keys = ":bdelete<CR>" },
    { on = "page", wait = HEADING .. "?.includes('Alpha')", timeout = 5000, note = "the document in its place" },

    -- By the × of the buffer list in the page.
    {
      on = "page",
      wait = "!!" .. CLOSER,
      timeout = 5000,
      note = "the × of doc.md in the group bar",
    },
    { on = "page", expect = "(" .. CLOSER .. ".click(), true)" },
    { on = "page", wait = NOTHING, timeout = 5000, note = "closed from the page" },

    -- A picture is shown by its name.
    { on = "editor", lua = [[return _G.edit("diagram.svg")]] },
    { on = "page", wait = PICTURE, timeout = 5000 },
    { on = "editor", keys = ":bdelete<CR>" },
    { on = "page", wait = NOTHING .. " && !(" .. PICTURE .. ")", timeout = 5000, note = "the picture is gone too" },
    { on = "editor", lua = [[return _G.edit("diagram.svg")]] },
    { on = "page", wait = PICTURE, timeout = 5000, note = "and comes back" },
  },
}
