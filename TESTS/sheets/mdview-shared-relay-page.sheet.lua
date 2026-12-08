-- The shared relay with two editors and one real page (task
-- mdview.nvim/blatt-shared-relay-mit-zwei-editor-kindern-und-einer-echten): a sheet with three targets (testing.nvim,
-- engine "multi"). Both editor children have `shared_relay.enabled` and use the relay and the client of this checkout;
-- each child has a state directory of its own, so the second one is pointed at the discovery file of the first (on a
-- real machine both are the same file).
-- * the second :MDView start opens no second page, and the page shows the second editor's document
-- * FocusGained in the other editor switches the page
-- * a ticked checkbox lands in the buffer of the editor whose document is on screen
-- * :qa in the first editor leaves the page, which shows the second one's document
-- Not covered: a real terminal reporting the focus (the event is raised in the child). That stays a hand check.
--   testing sheets step mdview.shared-relay-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  shared = true,
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { cursor_marker = "line" },
})]]

local FIRST = SETUP
  .. [[

vim.fn.writefile({ "# First editor", "", "- [ ] box of the first" }, _G.fixture .. "/doc.md")
assert(_G.open_doc())]]

local SECOND = SETUP
  .. [[

local shared = require("mdview.adapter.shared_relay")
shared.discovery_path = function() return "${discovery}" end
vim.fn.writefile({ "# Second editor", "", "- [ ] box of the second" }, _G.fixture .. "/doc.md")
assert(_G.open_doc())]]

local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

local ATTACHED = [[require("mdview.adapter.shared_relay").is_attached() and _G.relay_ready()]]
local FOCUS = [[vim.api.nvim_exec_autocmds("FocusGained", {})]]

local function shows(title, note)
  return {
    on = "page",
    wait = ("(t => t.includes('%s'))(document.querySelector('h1')?.textContent ?? '')"):format(title),
    timeout = 10000,
    note = note,
  }
end

return {
  id = "mdview.shared-relay-page",
  title = "mdview: two editors share one relay and one real page",
  task = "mdview.nvim/blatt-shared-relay-mit-zwei-editor-kindern-und-einer-echten",
  engine = "multi",
  targets = {
    editor = { engine = "rpc", size = { rows = 30, cols = 120 } },
    editor2 = { engine = "rpc", size = { rows = 30, cols = 120 } },
    page = { engine = "browser", size = { rows = 700, cols = 1000 } },
  },
  fakes = { "mdview-sheet-browser" },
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
    { on = "editor", lua = FIRST, timeout = 30000 },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = ATTACHED, timeout = 20000, note = "the first editor runs the shared relay" },
    { on = "editor", wait = [[#_G.browser() == 1]], timeout = 10000, note = "and opened one page" },
    { on = "editor", lua = LINK, as = "link" },
    {
      on = "editor",
      lua = [[return vim.fs.normalize(require("mdview.adapter.shared_relay").discovery_path())]],
      as = "discovery",
    },
    { on = "page", open = "${link}" },
    shows("First editor", "the page shows the first editor's document"),

    { on = "editor2", lua = SECOND, timeout = 30000 },
    { on = "editor2", keys = ":MDView start<CR>" },
    { on = "editor2", wait = ATTACHED, timeout = 20000, note = "the second editor attaches" },
    shows("Second editor", "the page shows the second editor's document"),
    { on = "editor2", expect = [[#_G.browser() == 0]], note = "and no second page was opened" },

    {
      on = "editor",
      wait = [[require("mdview.adapter.shared_relay").tab_room() ~= nil]],
      timeout = 8000,
      note = "its heartbeat has seen the page (it runs every two seconds)",
    },
    { on = "editor", lua = FOCUS, note = "the first editor gains the focus" },
    shows("First editor", "the page switches to it"),
    { on = "editor2", lua = FOCUS, note = "the second editor gains the focus" },
    shows("Second editor", "and back"),

    { on = "page", click = "#mdview-root input[type=checkbox]", note = "tick the box in the page" },
    {
      on = "editor2",
      wait = [[_G.buf_has("- [x] box of the second")]],
      timeout = 10000,
      note = "the tick lands in the editor on screen",
    },
    { on = "editor", expect = [[_G.buf_has("- [ ] box of the first")]], note = "and not in the other one" },

    { on = "editor2", lua = FOCUS },
    { on = "editor", lua = [[vim.schedule(function() vim.cmd("qa!") end)]], note = ":qa in the first editor" },
    { on = "editor2", lua = [[_G.t0 = vim.uv.now()]] },
    {
      on = "editor2",
      wait = [[vim.uv.now() - _G.t0 >= 4000]],
      timeout = 6000,
      note = "longer than the shutdown grace",
    },
    {
      on = "editor2",
      keys = "ggA, still here<Esc>",
      note = "the second editor goes on typing",
    },
    shows("Second editor, still here", "the page stayed and follows the second editor"),
    { on = "page", shot = "shared" },
  },
}
