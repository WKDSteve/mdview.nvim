-- The :MDView commands of the bindings checklist that only show in a real preview (BINDINGS-RUNTIME-CHECKLIST.md,
-- section ":MDView"), with the relay of this checkout and the client bundle in a real page: :MDView start opens the
-- preview, :MDView open a second tab on the same session, :MDView weblogs the relay's output; the overlay TOC, the
-- section cursor, blank lines, reveal, sync pause, pin, the theme and the controls change what the page shows. The browser adapter is replaced by a recorder (the page target opens what it was handed), as in
-- mdview-bars-page. mdview-bindings-commands and -views check the same commands up to the relay, without a page.
--   testing sheets step mdview.bindings-live --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { open_mode = "default", behavior = "reuse", cursor_marker = "line" },
})
_G.opened = {}
require("mdview.adapter.browser").open = function(url)
  _G.opened[#_G.opened + 1] = url
  return { open_mode = "default" }, nil
end
vim.o.hidden = true
vim.fn.writefile({
  "# Live",
  "",
  "para one",
  "",
  "",
  "",
  "para two",
  "",
  "# Second",
  "",
  "```private",
  "secret words",
  "```",
}, _G.fixture .. "/live.md")
vim.fn.writefile({ "# Other", "", "another document" }, _G.fixture .. "/other.md")
vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/live.md"))
-- The port of a preview URL: the same port is the same session.
function _G.port_of(url)
  return url and url:match("^https?://[^/]-:(%d+)/")
end
return vim.bo.filetype]]

local ROOT = "document.querySelector('#mdview-root')"
local HEADING = ROOT .. "?.querySelector('h1')?.textContent.includes('Live')"

return {
  id = "mdview.bindings-live",
  title = "The :MDView commands of the nvim config change what a real preview page shows",
  task = "mdview.nvim/bindings-checkliste-im-echten-browser-abnehmen",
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
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with live.md and other.md" },
    -- :MDView start, open, weblogs
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000, note = ":MDView start opened the preview" },
    { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = HEADING, timeout = 15000, note = "the page shows live.md" },
    { on = "editor", keys = ":MDView open<CR>" },
    {
      on = "editor",
      wait = [[#_G.opened >= 2 and _G.port_of(_G.opened[2]) == _G.port_of(_G.opened[1])]],
      timeout = 5000,
      note = ":MDView open opens a second tab on the same session",
    },
    { on = "editor", keys = ":MDView weblogs<CR>" },
    {
      on = "editor",
      wait = [[vim.bo.buftype == "nofile" and vim.api.nvim_buf_line_count(0) > 1]],
      timeout = 5000,
      note = ":MDView weblogs shows the relay's log",
    },
    { on = "editor", lua = [[vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/live.md")); return vim.bo.filetype]] },
    -- the live switches
    { on = "editor", keys = ":MDView overlay toc on<CR>" },
    {
      on = "page",
      wait = "document.querySelector('.mdview-toc')?.checkVisibility() === true",
      timeout = 5000,
      note = ":MDView overlay toc on shows the floating TOC",
    },
    { on = "editor", keys = ":MDView overlay toc off<CR>" },
    {
      on = "page",
      wait = "document.querySelector('.mdview-toc')?.checkVisibility() !== true",
      timeout = 5000,
      note = "and off hides it",
    },
    { on = "editor", keys = ":MDView cursor section<CR>" },
    { on = "editor", keys = "gg" },
    { on = "editor", keys = "9G", note = "the cursor in the second section" },
    {
      on = "page",
      wait = "!!document.querySelector('.mdview-section-active') && !!document.querySelector('.mdview-section-dim')",
      timeout = 5000,
      note = ":MDView cursor section dims all but the current section",
    },
    { on = "editor", keys = ":MDView blanklines on<CR>" },
    {
      on = "page",
      wait = "!!document.querySelector('.mdview-blank-spacer')",
      timeout = 5000,
      note = ":MDView blanklines on shows every blank line",
    },
    {
      on = "page",
      expect = "!!document.querySelector('[data-private]') && !" .. ROOT .. ".classList.contains('mdview-reveal-all')",
      note = "the ```private block is blurred",
    },
    { on = "editor", keys = ":MDView reveal on<CR>" },
    {
      on = "page",
      wait = ROOT .. ".classList.contains('mdview-reveal-all')",
      timeout = 5000,
      note = ":MDView reveal unblurs it",
    },
    { on = "editor", keys = ":MDView reveal off<CR>" },
    { on = "page", wait = "!" .. ROOT .. ".classList.contains('mdview-reveal-all')", timeout = 5000 },
    -- sync pause: the cursor (here the section cursor, still on "Second") no longer follows Neovim
    {
      on = "page",
      expect = "[...document.querySelectorAll('.mdview-section-active')].some(e => e.textContent.includes('Second'))",
      note = "the section cursor is on the second section",
    },
    { on = "editor", keys = ":MDView sync pause<CR>" },
    { on = "editor", keys = "3G", note = "the cursor back in the first section" },
    { on = "editor", lua = [[vim.wait(1500); return vim.fn.line(".")]] },
    {
      on = "page",
      expect = "[...document.querySelectorAll('.mdview-section-active')].some(e => e.textContent.includes('Second'))",
      note = ":MDView sync pause: the page's cursor stays where it was",
    },
    { on = "editor", keys = ":MDView sync resume<CR>" },
    {
      on = "page",
      wait = "[...document.querySelectorAll('.mdview-section-active')].some(e => e.textContent.includes('para one'))"
        .. " && ![...document.querySelectorAll('.mdview-section-active')].some(e => e.textContent.includes('Second'))",
      timeout = 5000,
      note = ":MDView sync resume brings it to the cursor at once",
    },
    -- pin
    { on = "editor", keys = ":MDView pin on<CR>" },
    {
      on = "editor",
      lua = [[vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/other.md")); vim.wait(1500); return vim.bo.filetype]],
      note = "enter other.md",
    },
    { on = "page", expect = HEADING, note = ":MDView pin keeps the page on live.md" },
    { on = "editor", keys = ":MDView pin off<CR>" },
    {
      on = "page",
      wait = ROOT .. "?.querySelector('h1')?.textContent.includes('Other')",
      timeout = 5000,
      note = "pin off catches it up with other.md",
    },
    -- theme
    { on = "editor", lua = [[_G.before = #_G.opened; return _G.before]] },
    { on = "editor", keys = ":MDView theme tokyonight-dark<CR>" },
    {
      on = "page",
      wait = "document.documentElement.getAttribute('data-theme') === 'dark' && !!" .. ROOT .. "?.querySelector('h1')",
      timeout = 15000,
      note = ":MDView theme tokyonight-dark turns the open page dark",
    },
    { on = "editor", expect = [[#_G.opened == _G.before]], note = "without a new tab" },
    -- controls
    { on = "editor", keys = ":MDView controls on<CR>" },
    {
      on = "page",
      wait = "document.querySelector('#mdf-status')?.textContent.includes('Neovim connected') === true",
      timeout = 15000,
      note = ":MDView controls on puts the controls around the document",
    },
    { on = "editor", keys = ":MDView controls off<CR>" },
    { on = "page", wait = "!document.querySelector('#mdf-status')", timeout = 5000, note = "and off takes them away" },
  },
  manual = {
    "The page in the real default browser: :MDView start opens one tab and the focus goes back to Neovim; the tokyonight-dark page, the dimmed sections and the blank lines read well",
    ":MDView write (mdview-open-default: without a session it starts the preview): in the browser a click on a block opens its editor and the caret follows the Neovim cursor",
  },
}
