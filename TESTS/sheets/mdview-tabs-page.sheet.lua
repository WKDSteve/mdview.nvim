-- Click and tabs in a real page: a click on a word moves the cursor of the editor
-- (mdview.nvim/klick-im-preview-setzt-nvim-cursor), a Ctrl-click on a link opens a
-- tab of its own (mdview.nvim/link-klick-im-neuen-preview-tab), and after
-- :MDView stop the same tab is taken over by the next :MDView start
-- (mdview.nvim/preview-tab-nach-neustart-wiederverwenden). The browser adapter is
-- replaced by a recorder: tab reuse is for the default open mode, which would
-- start the OS browser.
--   testing sheets step mdview.tabs-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { open_mode = "default", behavior = "reuse" },
  experimental = { click_navigate = true },
})
_G.opened = {}
require("mdview.adapter.browser").open = function(url)
  _G.opened[#_G.opened + 1] = url
  return { open_mode = "default" }, nil
end
vim.fn.writefile({ "# Tabs", "", "some words to click here", "", "[other](other.md)", "", '<input name="n">' }, _G.fixture .. "/doc.md")
vim.fn.writefile({ "# Other" }, _G.fixture .. "/other.md")
assert(_G.open_doc())]]

-- A click on the first letter of "click" in the paragraph.
local CLICK_WORD = [[(() => {
  const p = Array.from(document.querySelectorAll('#mdview-root p')).find(e => e.textContent.startsWith('some'));
  const walker = document.createTreeWalker(p, NodeFilter.SHOW_TEXT);
  const node = walker.nextNode();
  const at = node.textContent.indexOf('click');
  const range = document.createRange();
  range.setStart(node, at);
  range.setEnd(node, at + 1);
  const box = range.getBoundingClientRect();
  const init = { bubbles: true, cancelable: true, clientX: box.left + 1, clientY: box.top + box.height / 2 };
  p.querySelector('span[data-sp]').dispatchEvent(new MouseEvent('mousedown', init));
  p.querySelector('span[data-sp]').dispatchEvent(new MouseEvent('click', init));
  return true;
})()]]
local CTRL_CLICK_LINK = [[(document.querySelector('#mdview-root a').dispatchEvent(
  new MouseEvent('click', { bubbles: true, cancelable: true, ctrlKey: true })), true)]]
local HEADING = "document.querySelector('#mdview-root h1')?.textContent.includes('Tabs')"

return {
  id = "mdview.tabs-page",
  title = "mdview: a click moves the cursor, a link opens a second tab, and a restart takes the tab over",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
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
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with the relay and the client of this checkout" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000, note = "the start opened the preview" },
    { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = HEADING, timeout = 15000 },
    { on = "editor", keys = ":MDView clickcursor on<CR>" },
    {
      on = "page",
      wait = "!!document.querySelector('#mdview-root.mdview-click-cursor p span[data-sp]')",
      timeout = 10000,
    },
    {
      on = "page",
      expect = "getComputedStyle(document.querySelector('#mdview-root input')).caretColor !== 'rgba(0, 0, 0, 0)'",
      note = "a text field keeps its caret",
    },
    { on = "page", expect = CLICK_WORD, note = "click the word" },
    {
      on = "editor",
      wait = [[vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 3, 14 })]],
      timeout = 5000,
      note = "the cursor is on that word",
    },
    { on = "page", expect = CTRL_CLICK_LINK, note = "Ctrl-click the link" },
    {
      on = "editor",
      wait = [[#_G.opened == 2 and _G.opened[2]:find("other%.md") ~= nil]],
      timeout = 5000,
      note = "a second tab for the linked document",
    },
    { on = "editor", keys = ":MDView stop<CR>" },
    { on = "page", wait = "!!document.querySelector('.mdview-session-note')", timeout = 10000 },
    { on = "editor", lua = [[vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/doc.md"))]] },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000 },
    {
      on = "page",
      wait = HEADING .. " && !document.querySelector('.mdview-session-note')",
      timeout = 20000,
      note = "the old tab shows the new session",
    },
    { on = "editor", expect = [[#_G.opened == 2]], note = "and no further tab was opened" },
  },
}
