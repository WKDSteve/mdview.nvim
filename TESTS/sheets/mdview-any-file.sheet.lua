-- `any_file = true` (once a hand run, last on 2026-08-30), Neovim's half of its
-- cases 1 to 4, with the fixtures of TESTS/any_file and an open tab (TESTS/sheets/tab_standin.mjs):
-- * a Lua, a Python and a shell file reach the tab as they are, with the path the client picks the language from
-- * the cursor line and the number of lines go out for the proportional scroll
-- * the breadcrumbs of a "#"-comment language say "(top)", in the list and in the exported file
-- * a terminal, a help page, the quickfix list and mdview's own log do not take the preview over
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`). How the page
-- draws them (code, not Markdown; no cursor bar): TESTS/client/{languageForPath,fileKind}.test.ts. The flag off:
-- mdview-any-file-off. Left by hand: whether the lag of the scroll feels right.
return {
  id = "mdview.any-file",
  title = "mdview: any_file previews source files, and never a terminal, help, quickfix or the log",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_kind() ~= nil]],
      reason = "neither the relay of this checkout nor node for its stand-in",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
  },
  steps = {
    {
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ either = true, config = { any_file = true } })
      _G.sample = function(name) return vim.fs.normalize(vim.uv.fs_realpath("TESTS/any_file/" .. name)) end
      _G.open_sample = function(name) vim.cmd.edit(vim.fn.fnameescape(_G.sample(name))) end
      -- the headings of the breadcrumbs, per document: "sample.py: (top)"
      _G.crumbs = function()
        local out = {}
        for _, e in ipairs(require("mdview.core.breadcrumbs").snapshot()) do
          out[#out + 1] = vim.fs.basename(e.doc) .. ": " .. e.heading
        end
        return out
      end]],
      timeout = 30000,
      note = "mdview with any_file on",
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },

    -- 1. open and render
    { lua = [[_G.open_sample("sample.lua")]] },
    { keys = ":MDView start<CR>", note = "start on a Lua file" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { wait = [[#_G.browser() == 1 and _G.opened() == _G.sample("sample.lua")]], timeout = 15000, note = "one tab" },
    { lua = [[_G.t = _G.tab(_G.sample("sample.lua"))]], timeout = 30000 },
    {
      wait = [[(_G.t.last("content") or {}).text == table.concat(vim.fn.readfile(_G.sample("sample.lua")), "\n")]],
      timeout = 10000,
      note = "the tab gets the file as it is",
    },
    { keys = "Go-- typed<Esc>" },
    { wait = [[_G.t.shows("-- typed")]], timeout = 5000, note = "and an edit of it" },
    { keys = "u" },

    -- 2. scroll
    { keys = "35G" },
    { wait = [[(_G.t.last(1) or { text = "" }).text:find("^35/70") ~= nil]], timeout = 5000, note = "line 35 of 70" },
    { keys = "G" },
    { wait = [[(_G.t.last(1) or { text = "" }).text:find("^70/70") ~= nil]], timeout = 5000, note = "line 70 of 70" },

    -- 3. breadcrumbs
    { lua = [[_G.open_sample("sample.py")]] },
    { wait = [[_G.t.shows("# The last line of the file.") and _G.t.doc() == _G.sample("sample.py")]], timeout = 5000 },
    { lua = [[vim.wait(350)]], note = "a breadcrumb is taken at most every 300 ms" },
    { keys = "13Gjk", note = "to the heading-shaped comments" },
    { lua = [[vim.wait(350)]] },
    { keys = "G", note = "and past all of them" },
    { lua = [[_G.open_sample("sample.sh")]] },
    { wait = [[_G.t.doc() == _G.sample("sample.sh")]], timeout = 5000 },
    { lua = [[vim.wait(350)]] },
    { keys = "11G" },
    { lua = [[vim.wait(350)]] },
    { keys = "G" },
    { lua = [[vim.wait(350)]] },
    { lua = [[_G.open_sample("control.md")]] },
    { wait = [[_G.t.doc() == _G.sample("control.md")]], timeout = 5000 },
    { lua = [[vim.wait(350)]] },
    { keys = "gg" },
    { lua = [[vim.wait(350)]] },
    { keys = "G" },
    { expect = [[_G.quiet(_G.t)]], timeout = 8000 },
    {
      expect = [[(function()
        local seen = {}
        for _, c in ipairs(_G.crumbs()) do seen[c] = (seen[c] or 0) + 1 end
        return seen["sample.py: (top)"] == 1 and seen["sample.sh: (top)"] == 1 and #_G.crumbs() >= 4
          and _G.crumbs()[#_G.crumbs()]:find("^control%.md: #") ~= nil
      end)()]],
      note = '"(top)" once for each script; the Markdown file has its headings',
    },
    { keys = ":MDView breadcrumbs<CR>" },
    { expect = [[_G.buf_has("## sample.py") and not _G.buf_has("Helper functions")]], note = "the list says the same" },
    { keys = ":quit<CR>" },
    { lua = [[vim.cmd("MDView breadcrumbs export " .. vim.fn.fnameescape(_G.at("crumbs.md")))]] },
    {
      expect = [[(function()
        local text = table.concat(vim.fn.readfile(_G.at("crumbs.md")), "\n")
        return text:find("## sample.sh\n%- [%d:]+ — %(top%)\n## control.md") ~= nil
          and not text:find("Helper functions", 1, true)
      end)()]],
      note = "and the exported file",
    },

    -- 4. what is never previewed
    { lua = [[_G.open_sample("sample.lua")]] },
    { wait = [[_G.t.doc() == _G.sample("sample.lua")]], timeout = 5000 },
    { expect = [[_G.quiet(_G.t)]], timeout = 8000 },
    { lua = [[_G.before = _G.t.count(); _G.ring = #require("mdview.log").snapshot()]] },
    { keys = ":new<CR>:terminal<CR>", note = "a terminal" },
    { wait = [[vim.bo.buftype == "terminal"]], timeout = 5000 },
    { expect = [[_G.holds(400, "_G.t.count() == _G.before")]], note = "nothing goes to the tab" },
    { lua = [[vim.cmd("bdelete!")]] },
    { keys = ":help autocmd<CR>", note = "a help page" },
    { wait = [[vim.bo.buftype == "help"]], timeout = 5000 },
    { expect = [[_G.holds(400, "_G.t.count() == _G.before")]] },
    { keys = ":helpclose<CR>" },
    { keys = ":silent vimgrep /line/j TESTS/any_file/sample.lua<CR>:copen<CR>", note = "a filled quickfix list" },
    { wait = [[vim.bo.buftype == "quickfix" and vim.fn.line("$") > 1]], timeout = 5000 },
    { expect = [[_G.holds(400, "_G.t.count() == _G.before")]] },
    { keys = ":cclose<CR>" },
    { keys = ":MDView log<CR>", note = "mdview's own log" },
    { wait = [[vim.api.nvim_buf_get_name(0):find("mdview://log", 1, true) ~= nil]], timeout = 5000 },
    {
      expect = [[_G.holds(800, "_G.t.count() == _G.before and #require('mdview.log').snapshot() < _G.ring + 20")]],
      timeout = 5000,
      note = "not sent, and the log does not feed itself",
    },
    { keys = ":quit<CR>" },
    { expect = [[_G.t.doc() == _G.sample("sample.lua")]], note = "the tab shows sample.lua all the time" },

    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  },
}
