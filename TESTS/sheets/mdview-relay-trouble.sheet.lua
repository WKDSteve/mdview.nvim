-- The relay goes wrong, or stops and starts: what the user is told, and that the next `:MDView start` works. With the
-- relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- * the port is taken: the relay moves to another one, and the tab is opened there
-- * stop and start again: a new relay, a new tab, the old one gone
-- * the relay is killed while a preview runs: a message, the session ends, `:MDView start` begins a new one
-- A relay that never answers, or ends at once: mdview-relay-silent, mdview-relay-exit.
return {
  id = "mdview.relay-trouble",
  title = "mdview: a taken port, stop and start, and a relay that is killed",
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
      _G.relay.setup({ either = true })
      -- the port of the n-th tab's URL
      _G.url_port = function(n)
        return tonumber(table.concat(_G.browser()[n].argv, " "):match("http://localhost:(%d+)/"))
      end
      _G.other = assert(vim.uv.new_tcp())
      assert(_G.other:bind("127.0.0.1", _G.port))
      assert(_G.other:listen(8, function() end))]],
      timeout = 30000,
      note = "another program listens on mdview's port",
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready()]], timeout = 15000 },
    { wait = [[#_G.browser() == 1]], timeout = 15000 },
    {
      expect = [[_G.url_port(1) == vim.g.mdview_server_port and _G.url_port(1) ~= _G.port]],
      note = "the relay took another port, and the tab is opened there",
    },
    { lua = [[_G.other:close(); _G.old = vim.g.mdview_server_port]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[_G.heard("[mdview] stopped") and not _G.listening(_G.old)]], timeout = 5000, note = "stop ends it" },
    { expect = [[not _G.heard("server exited")]], note = "a stop is no crash" },

    { keys = ":MDView start<CR>", note = "start again" },
    { wait = [[_G.relay_ready() and #_G.browser() == 2]], timeout = 15000 },
    { expect = [[_G.url_port(2) == _G.port]], note = "on its own port now" },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000, note = "the tab shows the document" },
    { lua = [[_G.token = require("mdview.core.state").get_token()]] },

    { lua = [[vim.uv.kill(require("mdview.core.state").get_proc().pid, "sigkill")]], note = "the relay is killed" },
    { wait = [[_G.heard("server exited (code=")]], timeout = 5000, note = "the user is told" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000, note = "the session is over" },
    { keys = "Gomore<Esc>", note = "typing goes on" },
    { expect = [[_G.holds(500, "vim.v.errmsg == ''") and not _G.heard("failed")]], note = "without an error" },
    { keys = ":MDView start<CR>" },
    {
      wait = [[_G.relay_ready() and #_G.browser() == 3]],
      timeout = 15000,
      note = "start begins a new one, with a tab",
    },
    { expect = [[require("mdview.core.state").get_token() ~= _G.token]], note = "and a new token" },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("more")]], timeout = 10000, note = "with what was typed meanwhile" },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
  },
}
