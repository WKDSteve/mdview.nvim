-- The two buttons of the file dialog in a real page: one lists Neovim's cwd, the other the folder of the document the
-- page shows. They mark the folder that is listed, keep the focus, follow Neovim while the dialog is open, and the one
-- for the document is off when none is open. The browser adapter is replaced by a recorder, as in mdview-tabs-page.
--   testing sheets step mdview.file-dialog-folders-page --headed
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
for _, name in ipairs({ "deep/er/a.md", "deep/er/sub/b.md", "other/c.md" }) do
  local path = _G.fixture .. "/" .. name
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile({ "# " .. name }, path)
end
vim.cmd.cd(vim.fn.fnameescape(_G.fixture))
function _G.edit(name)
  vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/" .. name))
  return true
end
assert(_G.edit("deep/er/a.md"))]]

local EXPLORER = [[document.querySelector('#mdview-groupbar [data-href="mdview-tab:files"]')]]
local HEADING = "document.querySelector('#mdview-root h1')?.textContent"
local function button(place)
  return ("document.querySelector('#mdview-filepicker [data-place=%s]')"):format(place)
end
local FILES = "[...document.querySelectorAll('.mdview-filepicker-file')].map(b => b.dataset.path).join()"
local function lists(files, cwd, doc)
  return ("%s === '%s' && %s.ariaPressed === '%s' && %s.ariaPressed === '%s'"):format(
    FILES,
    files,
    button("cwd"),
    cwd and "true" or "false",
    button("doc"),
    doc and "true" or "false"
  )
end
local ALL = "deep/er/a.md,deep/er/sub/b.md,doc.md,other/c.md,web/index.html"

return {
  id = "mdview.file-dialog-folders-page",
  title = "mdview: the file dialog goes back and forth between the cwd and the folder of the document",
  task = "mdview.nvim/file-dialog-switch-between-neovim-s-cwd-and-the-folder-of",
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
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview on a file deep below the cwd" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000, note = "the start opened the preview" },
    { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = "!!" .. EXPLORER .. " && " .. HEADING .. "?.includes('a.md')", timeout = 15000 },
    { on = "page", expect = "(" .. EXPLORER .. ".click(), true)", note = "the explorer icon" },
    { on = "page", wait = lists(ALL, true, false), timeout = 10000, note = "the cwd first, as before" },
    { on = "page", expect = button("doc") .. ".textContent.endsWith('/deep/er')", note = "it says which folder it is" },
    { on = "page", shot = "folders-cwd" },

    -- There and back, by mouse and by keyboard.
    { on = "page", click = "#mdview-filepicker [data-place=doc]" },
    { on = "page", wait = lists("a.md,sub/b.md", false, true), timeout = 5000, note = "the folder of the document" },
    { on = "page", expect = "document.activeElement === " .. button("doc"), note = "the focus stays" },
    { on = "page", focus = "#mdview-filepicker [data-place=cwd]" },
    { on = "page", press = "Enter" },
    { on = "page", wait = lists(ALL, true, false), timeout = 5000, note = "and back" },
    { on = "page", click = "#mdview-filepicker [data-place=doc]" },
    { on = "page", wait = lists("a.md,sub/b.md", false, true), timeout = 5000 },

    -- Neovim moves on while the dialog is open: the list stays, the button means the new folder.
    { on = "editor", lua = [[return _G.edit("other/c.md")]] },
    {
      on = "page",
      wait = button("doc") .. ".textContent.endsWith('/other') && " .. lists("a.md,sub/b.md", false, false),
      timeout = 5000,
      note = "another document",
    },
    { on = "editor", lua = [[vim.cmd.cd("other") return true]] },
    {
      on = "page",
      wait = button("doc") .. ".textContent.includes('the same folder')",
      timeout = 5000,
      note = "another cwd, the folder of the document",
    },
    { on = "editor", keys = ":%bdelete<CR>" },
    {
      on = "page",
      wait = button("doc")
        .. ".ariaDisabled === 'true' && "
        .. button("doc")
        .. ".textContent.includes('No document is open')",
      timeout = 5000,
      note = "no document: off, and it says why",
    },
    { on = "page", shot = "folders-off" },
  },
}
