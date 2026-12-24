-- `browser.keycast.scope = "insert_protected"` (was a hand run of mdview-keycast-page): typed text goes to the tab, a
-- secret never does. Every message a tab gets is read by the tab stand-in (TESTS/sheets/tab_standin.mjs), so this sees
-- what leaves Neovim, not only what the pill draws. ui.nvim's capture is the real one.
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- Left by hand: the answer to `:confirm bdelete` (a headless editor never gives those keys to `vim.on_key`, so a sheet
-- would pass whatever ui.nvim does), and how the pill reads.
-- below .deps/ in CI, else beside the checkout
local UI =
  [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)("ui.nvim")]]

return {
  id = "mdview.keycast-secrets",
  title = "mdview: with insert_protected the tab gets typed text, but no password and nothing from a terminal",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  prompts = "real",
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_kind() ~= nil]],
      reason = "neither the relay of this checkout nor node for its stand-in",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
    {
      lua = "vim.uv.fs_stat(vim.fs.joinpath(" .. UI .. ', "lua/ui/screenkey/init.lua")) ~= nil',
      reason = "no checkout of ui.nvim in .deps/ or beside this one",
    },
  },
  steps = {
    {
      lua = "vim.opt.rtp:prepend(" .. UI .. ")" .. [[
      _G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({
        either = true,
        browser = { overlays = { keycast = true }, keycast = { scope = "insert_protected" } },
      })
      -- Everything the pill was ever told, one batch after the other.
      _G.keys = function()
        local out = {}
        for _, m in ipairs(_G.t.got) do
          if m.kind == 8 then out[#out + 1] = vim.json.decode(m.text).text end
        end
        return table.concat(out, "\n")
      end
      _G.cast = function(text) return _G.keys():find(text, 1, true) ~= nil end
      -- Nothing of `text`, not even its first three characters (a batch may end inside a word).
      _G.kept = function(text) return not _G.cast(text:sub(1, 3)) and not _G.cast(text:sub(-3)) end]],
      timeout = 30000,
      note = "mdview with the keycast overlay on",
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000 },
    { input = "ovisible" },
    { wait = [[_G.cast("visible")]], timeout = 5000, note = "text typed in Insert mode is shown" },
    { input = "<Esc>" },
    { wait = [[vim.api.nvim_get_mode().mode == "n"]] },
    { input = ":echo 'cmdline'" },
    { wait = [[_G.cast("cmdline")]], timeout = 5000, note = "and a command line" },
    { input = "<C-u><Esc>" },
    { wait = [[vim.api.nvim_get_mode().mode == "n"]] },

    { input = ":lua _G.pw = vim.fn.inputsecret('pw: ')<CR>", note = "a password question" },
    { lua = [[vim.wait(300)]] },
    { input = "xqzhunter<CR>" },
    { wait = [[_G.pw == "xqzhunter"]], timeout = 5000, note = "it was typed" },
    { expect = [[_G.quiet(_G.t) and _G.kept("xqzhunter")]], timeout = 8000, note = "and never left Neovim" },

    {
      lua = [[require("ui.kit").input({ prompt = "Token", secret = true, on_submit = function(v) _G.token = v end })]],
      note = "a secret prompt of ui.kit",
    },
    { wait = [[vim.api.nvim_get_mode().mode == "i"]], timeout = 5000 },
    { input = "wvjtoken<CR>" },
    { wait = [[_G.token == "wvjtoken"]], timeout = 5000 },
    { expect = [[_G.quiet(_G.t) and _G.kept("wvjtoken")]], timeout = 8000, note = "never left Neovim" },

    { lua = [[vim.cmd("new | terminal"); vim.cmd("startinsert")]], note = "a terminal" },
    { wait = [[vim.api.nvim_get_mode().mode == "t"]], timeout = 5000 },
    { input = "kfwsudo" },
    { wait = [[_G.buf_has("kfwsudo")]], timeout = 10000 },
    { expect = [[_G.quiet(_G.t) and _G.kept("kfwsudo")]], timeout = 8000, note = "what is typed there neither" },
    { input = "<C-\\><C-n>" },
    { wait = [[vim.api.nvim_get_mode().mode == "nt"]], timeout = 5000 },
    { lua = [[vim.cmd("bdelete!")]] },
    { input = "ggjj" },
    { wait = [[_G.keys():match("jj%s*$") ~= nil]], timeout = 5000, note = "the capture still runs" },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  },
}
