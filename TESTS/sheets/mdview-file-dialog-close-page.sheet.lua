-- The red × of the file dialog in a real page: a file that is open in Neovim as a buffer has it before Tab, Split and
-- Buffer; a click closes the buffer and leaves the dialog open, with its search, its scroll position and the focus.
-- Unsaved changes ask first ("Discard?"), and the × follows what Neovim opens, changes and closes in the meantime.
-- The browser adapter is replaced by a recorder, as in mdview-tabs-page.
--   testing sheets step mdview.file-dialog-close-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { open_mode = "default", behavior = "reuse", group_bar = true },
  experimental = { click_navigate = true },
})
_G.opened = {}
require("mdview.adapter.browser").open = function(url)
  _G.opened[#_G.opened + 1] = url
  return { open_mode = "default" }, nil
end
vim.o.hidden = true
-- Enough of them for the list to scroll.
for i = 10, 60 do
  vim.fn.writefile({ "# Note " .. i, "", "text" }, ("%s/note-%d.md"):format(_G.fixture, i))
end
vim.cmd.cd(vim.fn.fnameescape(_G.fixture))
function _G.buf(name)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[b].buflisted and vim.api.nvim_buf_get_name(b):gsub("\\", "/"):match("/" .. vim.pesc(name) .. "$") then
      return b
    end
  end
end
assert(_G.open_doc())]]

local EXPLORER = [[document.querySelector('#mdview-groupbar [data-href="mdview-tab:files"]')]]
local DIALOG_OPEN = "!!document.querySelector('#mdview-filepicker[open]')"
local LIST = "document.querySelector('.mdview-filepicker-list')"
local SEARCH = "document.querySelector('#mdview-filepicker-search')"

local function row(name)
  return ([[document.querySelector('.mdview-filepicker-file[data-path="%s"]').closest('li')]]):format(name)
end
local function cross(name)
  return row(name) .. ".querySelector('button.mdview-tab-close')"
end
local function has(name)
  return cross(name) .. " !== null"
end
local function selector(name)
  return ([[#mdview-filepicker li:has([data-path="%s"]) button.mdview-tab-close]]):format(name)
end

return {
  id = "mdview.file-dialog-close-page",
  title = "mdview: a red × in the file dialog closes a file that is open as a buffer, the dialog stays",
  task = "mdview.nvim/file-dialog-a-red-x-closes-a-file-that-is-open-as-a-buffer",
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
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with a folder of Markdown files" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000, note = "the start opened the preview" },
    { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = "!!" .. EXPLORER, timeout = 15000, note = "the group bar has the explorer icon" },
    { on = "page", expect = "(" .. EXPLORER .. ".click(), true)", note = "the explorer icon" },
    { on = "page", wait = DIALOG_OPEN, timeout = 10000 },

    -- Which rows have it, where, and how it looks.
    { on = "page", wait = has("doc.md"), timeout = 5000, note = "doc.md is open: it has a ×" },
    {
      on = "page",
      expect = "document.querySelectorAll('#mdview-filepicker .mdview-tab-close').length === 1",
      note = "no other row has one",
    },
    {
      on = "page",
      expect = "[..."
        .. row("doc.md")
        .. ".querySelectorAll('button')].map(b => b.textContent).join()"
        .. " === 'doc.md,×,Tab,Split,Buffer'",
      note = "before Tab, Split and Buffer",
    },
    {
      on = "page",
      expect = "getComputedStyle(" .. cross("doc.md") .. ").color === 'rgb(248, 113, 113)'",
      note = "red",
    },
    {
      on = "page",
      expect = "new Set([...document.querySelectorAll('#mdview-filepicker [data-where=tab]')]"
        .. ".map(b => Math.round(b.getBoundingClientRect().left))).size === 1",
      note = "the buttons of all rows stay in line",
    },
    {
      on = "page",
      expect = "(r => r.width >= 24 && r.height >= 24)(" .. cross("doc.md") .. ".getBoundingClientRect())",
      note = "large enough to hit",
    },

    -- Neovim opens files meanwhile; one is closed far down a searched list.
    { on = "editor", lua = [[vim.cmd("badd note-20.md | badd note-55.md | badd note-57.md")]] },
    { on = "page", wait = has("note-55.md"), timeout = 5000, note = "opened in Neovim: the × comes" },
    {
      on = "page",
      expect = "(" .. SEARCH .. ".value = 'note', " .. SEARCH .. ".dispatchEvent(new Event('input')), true)",
      note = "a search",
    },
    { on = "page", expect = "(" .. LIST .. ".scrollTop = 1e6, " .. LIST .. ".scrollTop > 100)" },
    { on = "page", expect = "(window.at = " .. LIST .. ".scrollTop, true)" },
    { on = "page", shot = "red-x" },
    { on = "page", click = selector("note-55.md"), note = "the × of note-55.md" },
    { on = "editor", wait = [[_G.buf("note-55.md") == nil]], timeout = 5000, note = "the buffer is closed" },
    { on = "page", wait = "!(" .. has("note-55.md") .. ")", timeout = 5000, note = "its × is gone" },
    { on = "page", expect = DIALOG_OPEN, note = "the dialog is still open" },
    { on = "page", expect = SEARCH .. ".value === 'note' && " .. LIST .. ".scrollTop === window.at" },
    {
      on = "page",
      expect = "document.activeElement === " .. row("note-55.md") .. ".querySelector('button')",
      note = "the focus stays in the row",
    },
    {
      on = "page",
      wait = "document.querySelector('.mdview-filepicker-status').textContent === 'note-55.md closed'",
      timeout = 5000,
      note = "the dialog says so",
    },

    -- Unsaved changes ask first.
    {
      on = "editor",
      lua = [[
vim.fn.bufload(_G.buf("note-57.md"))
vim.api.nvim_buf_set_lines(_G.buf("note-57.md"), 0, -1, false, { "changed" })]],
      note = "note-57.md has unsaved changes",
    },
    { on = "page", wait = cross("note-57.md") .. "?.hasAttribute('data-confirm')", timeout = 5000 },
    { on = "page", click = selector("note-57.md") },
    { on = "page", expect = cross("note-57.md") .. ".textContent === 'Discard?'" },
    { on = "editor", expect = [[_G.buf("note-57.md") ~= nil]], note = "one click does not close it" },
    { on = "page", click = selector("note-57.md") },
    { on = "editor", wait = [[_G.buf("note-57.md") == nil]], timeout = 5000, note = "the second one does" },
    { on = "page", wait = "!(" .. has("note-57.md") .. ")", timeout = 5000 },

    -- A Shift-click opens in the background: the × comes; closed in Neovim: it goes.
    {
      on = "page",
      expect = "("
        .. row("note-60.md")
        .. ".querySelector('button')"
        .. ".dispatchEvent(new MouseEvent('click', { bubbles: true, shiftKey: true })), true)",
      note = "shift and path of note-60.md",
    },
    { on = "page", wait = has("note-60.md"), timeout = 5000 },
    { on = "editor", lua = [[vim.cmd("bdelete " .. _G.buf("note-60.md"))]] },
    { on = "page", wait = "!(" .. has("note-60.md") .. ")", timeout = 5000 },

    -- The document in front: its window stays and shows another buffer.
    {
      on = "page",
      expect = "(" .. SEARCH .. ".value = '', " .. SEARCH .. ".dispatchEvent(new Event('input')), true)",
    },
    { on = "page", focus = selector("doc.md") },
    { on = "page", press = "Enter", note = "by keyboard" },
    { on = "editor", wait = [[_G.buf("doc.md") == nil]], timeout = 5000 },
    {
      on = "editor",
      expect = [[#vim.api.nvim_list_wins() == 1 and vim.api.nvim_get_current_buf() == _G.buf("note-20.md")]],
    },
    { on = "page", wait = "!(" .. has("doc.md") .. ")", timeout = 5000 },
    { on = "page", expect = DIALOG_OPEN, note = "the dialog outlives the document it was opened over" },
  },
}
