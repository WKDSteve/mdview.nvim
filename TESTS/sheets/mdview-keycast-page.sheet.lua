-- The keycast overlay with the real ui.nvim capture, the relay of this checkout and the client bundle in a real page
-- (the keycast part of the Abnahme-Runde): :MDView overlay keycast on shows the keys typed in Neovim as a pill; with
-- the default scope "normal" the text typed in Insert mode and on the command line never reaches the page, only `i`,
-- `:` and the commands; off hides the pill and sends nothing more. The page records every text the pill showed.
-- The browser adapter is replaced by a recorder, as in mdview-bars-page.
-- Left by hand: the scope insert_protected with a secret prompt, confirm() in a real terminal, and whether the pill
-- reads well on a projector.
--   testing sheets step mdview.keycast-page --headed

-- ui.nvim: below .deps/ in CI, else beside the checkout
local UI = [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) ]]
  .. [[return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)("ui.nvim")]]

local SETUP = [[
vim.opt.rtp:prepend(]] .. UI .. [[)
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
assert(_G.open_doc())
return require("mdview.core.keycast").available()]]

-- Every text the pill showed, in order (the pill fades; the record does not).
local RECORD = "(() => { const pill = document.querySelector('.mdview-keycast'); if (!pill) return false;"
  .. " window.__keycast = []; new MutationObserver(() => window.__keycast.push(pill.textContent))"
  .. ".observe(pill, { childList: true, characterData: true, subtree: true }); return true; })()"
local SHOWN = "(window.__keycast || []).join('\\n')"

return {
  id = "mdview.keycast-page",
  title = "mdview: the keycast pill shows the keys typed in Neovim, never the typed text, and stops when off",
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
    {
      lua = "vim.uv.fs_stat(vim.fs.joinpath(" .. UI .. ', "lua/ui/screenkey/init.lua")) ~= nil',
      reason = "no checkout of ui.nvim in .deps/ or beside this one",
    },
  },
  steps = {
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with doc.md and ui.nvim's capture" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000 },
    { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = "!!document.querySelector('#mdview-root h1')", timeout = 15000 },
    { on = "editor", keys = ":MDView overlay keycast on<CR>" },
    { on = "page", wait = RECORD, timeout = 5000, note = "the pill is in the page; its texts are recorded" },
    { on = "editor", keys = "ggjj", note = "type j j in Normal mode" },
    {
      on = "page",
      wait = "document.querySelector('.mdview-keycast').classList.contains('mdview-keycast-on')"
        .. " && document.querySelector('.mdview-keycast').textContent.includes('j')",
      timeout = 5000,
      note = "the pill shows them",
    },
    { on = "editor", keys = "otopsecret<Esc>", note = "type a line in Insert mode" },
    { on = "editor", keys = ":echo 'cmdlinesecret'<CR>", note = "and a command line" },
    { on = "editor", lua = [[vim.wait(1000); return vim.fn.getline(".")]] },
    {
      on = "page",
      expect = "(() => { const s = "
        .. SHOWN
        .. "; return s.includes('o') && s.includes(':')"
        .. " && !s.includes('topsecret') && !s.includes('cmdlinesecret'); })()",
      note = "scope normal: o and : are shown, the typed text is not",
    },
    { on = "editor", keys = ":MDView overlay keycast off<CR>" },
    {
      on = "page",
      wait = "!document.querySelector('.mdview-keycast')?.classList.contains('mdview-keycast-on')",
      timeout = 5000,
      note = "off hides the pill at once",
    },
    { on = "page", expect = "(window.__keycast = [], true)" },
    { on = "editor", keys = "kk" },
    { on = "editor", lua = [[vim.wait(1000); return true]] },
    {
      on = "page",
      expect = "!" .. SHOWN .. ".includes('k')",
      note = "after off no key reaches the page",
    },
  },
  manual = {
    "browser.keycast.scope = 'insert_protected' (restart the session): Insert and command-line text show; a typed password of :lua vim.fn.inputsecret('pw: '), a ui.kit secret prompt and keys typed in a :terminal do not",
    "In a real terminal: :confirm bdelete of a modified buffer does not show the answer",
    "The pill reads well on a projector or in a screen recording (size, contrast, position)",
  },
}
