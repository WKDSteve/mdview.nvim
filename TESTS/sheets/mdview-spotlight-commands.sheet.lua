-- The spotlight mirror driven by spotlight.nvim's own commands (once points 1 to 5, 7
-- and 8 of a hand run): what the tab is told after `:Spotlight toggle` on a word and on a part of one, an edit, `clear`,
-- `sets switch`, another colorscheme, and `:MDView spotlight off` and `on`. mdview-spotlight-mirror measures the time and
-- the colors through spotlight.nvim's API; what the page marks for such a state (whole words only, the cap, a reload)
-- is in TESTS/client/spotlightMirror*.test.ts and TESTS/browser/spotlight_mirror.e2e.mjs.
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- below .deps/ in CI, else beside the checkout
local SPOT =
  [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)("spotlight.nvim")]]

return {
  id = "mdview.spotlight-commands",
  title = "mdview: every :Spotlight command that changes a mark changes what the tab holds",
  task = "mdview.nvim/spotlight-mirror-live-check",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_kind() ~= nil]],
      reason = "neither the relay of this checkout nor node for its stand-in",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
    {
      lua = "vim.uv.fs_stat(" .. SPOT .. ") ~= nil",
      reason = "no checkout of spotlight.nvim in .deps/ or beside this one",
    },
  },
  steps = {
    {
      lua = "vim.opt.rtp:prepend(" .. SPOT .. ")" .. [[
      _G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ either = true, browser = { spotlight_max_matches = 7 } })
      require("spotlight").setup({})
      -- The newest state the tab holds: "text:kind[:i]" per mark, sorted; nil before the first one.
      _G.state = function() local m = _G.t.last(7) return m and vim.json.decode(m.text) end
      _G.marks = function()
        local out = {}
        for _, it in ipairs((_G.state() or { items = {} }).items) do
          out[#out + 1] = it.text .. ":" .. it.kind .. (it.ignoreCase and ":i" or "")
        end
        table.sort(out)
        return table.concat(out, " ")
      end
      _G.states = function()
        local n = 0
        for _, m in ipairs(_G.t.got) do n = n + (m.kind == 7 and 1 or 0) end
        return n
      end]],
      timeout = 30000,
      note = "spotlight.nvim and mdview",
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000, note = "the tab shows doc.md" },

    { keys = "gg/first<CR>:Spotlight toggle<CR>", note = "the cursor on `first`" },
    { wait = [[_G.marks() == "first:word"]], timeout = 3000, note = "a whole word, its case as written" },
    { expect = [[_G.state().max == 7]], note = "with the cap of spotlight_max_matches" },
    { keys = "/second<CR>vll:Spotlight toggle<CR>", note = "a part of a word, selected" },
    { wait = [[_G.marks() == "first:word sec:literal"]], timeout = 3000, note = "marked inside words too" },

    { lua = [[_G.n = _G.states()]] },
    { keys = "Gomore<Esc>", note = "edit the document" },
    { wait = [[_G.t.shows("more")]], timeout = 5000 },
    { expect = [[_G.marks() == "first:word sec:literal"]], note = "the marks stay" },

    { keys = ":Spotlight sets save one<CR>:Spotlight clear<CR>" },
    { wait = [[_G.states() > _G.n and _G.marks() == ""]], timeout = 3000, note = "clear empties the tab" },
    { keys = "gg/Beta<CR>:Spotlight toggle<CR>:Spotlight sets save two<CR>" },
    { wait = [[_G.marks() == "Beta:word"]], timeout = 3000 },
    { expect = [[_G.quiet(_G.t)]], timeout = 8000 },
    { lua = [[_G.n = _G.states()]] },
    { keys = ":Spotlight sets switch one<CR>" },
    { wait = [[_G.marks() == "first:word sec:literal"]], timeout = 3000, note = "another set" },
    { expect = [[_G.quiet(_G.t) and _G.states() == _G.n + 1]], timeout = 8000, note = "in one update, no flicker" },

    { keys = ":set background=light<CR>:colorscheme shine<CR>", note = "another colorscheme" },
    { expect = [[_G.quiet(_G.t)]], timeout = 8000 },
    {
      expect = [[vim.deep_equal(vim.tbl_map(function(c) return c.bg end, _G.state().colors),
        vim.tbl_map(function(c) return c.bg end, require("spotlight").colors()))]],
      note = "the tab has spotlight.nvim's colors of now",
    },

    { keys = ":MDView spotlight off<CR>" },
    { wait = [[_G.marks() == ""]], timeout = 3000, note = "off takes the marks away" },
    { keys = "gg/Alpha<CR>:Spotlight toggle<CR>" },
    { expect = [[_G.holds(500, "_G.marks() == ''")]], note = "and nothing is sent while it is off" },
    { keys = ":MDView spotlight on<CR>" },
    { wait = [[_G.marks() == "Alpha:word first:word sec:literal"]], timeout = 3000, note = "on brings them back" },

    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
    { lua = [[require("mdview.config").defaults.browser.spotlight_sync = false]], note = "spotlight_sync = false" },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 2]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("more")]], timeout = 10000 },
    { keys = "gg/task<CR>:Spotlight toggle<CR>" },
    { expect = [[_G.holds(600, "_G.t.last(7) == nil")]], note = "nothing is ever sent" },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  },
}
