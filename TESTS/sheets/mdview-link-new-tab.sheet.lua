-- A Ctrl or middle click on a link: the page sends both as `intent=new` to /nav (TESTS/client/clickNav.dom.test.ts),
-- Neovim opens exactly one more tab and leaves the first one and its own window alone; the same click again opens none.
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
return {
  id = "mdview.link-new-tab",
  title = "mdview: a Ctrl or middle click opens exactly one second tab",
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
      _G.relay.setup({ either = true, files = { ["other.md"] = { "# Other", "", "- [ ] other task" } } })]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000 },
    { lua = [[_G.page("nav", "other.md", "&intent=new")]], note = "Ctrl-click on a link to other.md" },
    { wait = [[#_G.browser() == 2]], timeout = 15000, note = "a second tab" },
    { expect = [[_G.opened() == "tab:" .. _G.at("other.md")]], note = "in a room of its own" },
    { lua = [[_G.second = _G.tab(_G.opened())]], timeout = 30000 },
    { wait = [[_G.second.shows("other task")]], timeout = 10000, note = "it shows other.md" },
    {
      expect = [[_G.t.shows("text") and _G.t.doc() == _G.at("doc.md") and vim.api.nvim_buf_get_name(0) == _G.at("doc.md")]],
      note = "the first tab and the window keep doc.md",
    },
    { lua = [[_G.page("nav", "other.md", "&intent=new")]], note = "the same click again" },
    {
      wait = [[(_G.t.last(5) or { tail = "" }).tail:find("another tab", 1, true) ~= nil
        or (_G.t.last(5) or { text = "" }).text:find("Already open", 1, true) ~= nil]],
      timeout = 5000,
      note = "the page is told that it is open",
    },
    { expect = [[_G.holds(1000, "#_G.browser() == 2")]], note = "exactly one second tab" },
    { lua = [[_G.page("nav", "other.md")]], note = "a plain click" },
    { wait = [[_G.t.shows("other task")]], timeout = 10000, note = "stays in the first tab" },
    { expect = [[#_G.browser() == 2]] },
    { lua = [[_G.second.job:kill(9)]] },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
  },
}
