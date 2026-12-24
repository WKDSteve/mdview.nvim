-- One relay for two Neovim instances, and one of them is killed (SIGKILL: nothing of it says goodbye). The other
-- instance is a real second Neovim, and it is the one that started the relay: the relay has to outlive it.
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- Left by hand: a real terminal that reports its focus (the event is raised here), and a real page
-- (mdview.shared-relay-page). A crash of the relay itself is mdview.shared-relay-stale.
return {
  id = "mdview.shared-relay-crash",
  title = "mdview: two instances share a relay and a tab, and the one left after a crash keeps both",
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
      _G.relay.setup({ either = true, shared = true, idle_timeout_s = 5 })
      _G.shared = require("mdview.adapter.shared_relay")
      _G.focus = [=[vim.api.nvim_exec_autocmds("FocusGained", {})]=]
      -- The instances the relay counts.
      _G.instances = function()
        local info = _G.shared.discover()
        return info and info.status.clients
      end
      _G.other = _G.second_nvim({
        either = true,
        shared = true,
        idle_timeout_s = 5,
        files = { ["b.md"] = { "# B", "", "- [ ] task of the other" } },
      })]],
      timeout = 30000,
      note = "two Neovim instances with shared_relay.enabled",
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    {
      lua = [[_G.other.lua('_G.edit("b.md"); vim.cmd("MDView start")')]],
      timeout = 15000,
      note = "the other one starts",
    },
    {
      wait = [[_G.other.lua("return _G.relay_ready()") and #_G.browser() == 1]],
      timeout = 15000,
      note = "it runs the relay and opens the tab",
    },
    { lua = [[_G.t = _G.tab(_G.opened(), _G.shared.read_discovery())]], timeout = 30000 },
    { wait = [[_G.t.shows("task of the other")]], timeout = 10000, note = "the tab shows its document" },

    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>", note = "start here" },
    { wait = [[_G.relay_ready() and _G.t.shows("text")]], timeout = 15000, note = "the same tab shows this one's" },
    { expect = [[#_G.browser() == 1 and _G.instances() == 2]], note = "one tab, one relay, two instances" },
    { lua = [[_G.other.lua(_G.focus)]], note = "the other one gets the focus" },
    { wait = [[_G.t.shows("task of the other")]], timeout = 10000, note = "the tab follows" },
    {
      lua = [[_G.page("toggle", "3:1", "&doc=" .. require("lib.nvim.uri").encode(_G.t.doc(), "rfc2396"))]],
      note = "a tick in the page",
    },
    {
      wait = [[_G.other.lua('return _G.buf_has("- [x] task of the other")')]],
      timeout = 5000,
      note = "lands in the instance on screen",
    },
    { expect = [[_G.buf_has("- [ ] first task") and _G.buf_has("- [ ] second task")]], note = "and not here" },

    { lua = [[_G.other.kill()]], note = "the other one crashes" },
    { wait = [[_G.other.gone]], timeout = 5000 },
    { expect = [[_G.holds(1000, "_G.t.last(2) == nil") and _G.relay_ready()]], note = "the tab stays open" },
    { lua = [[vim.api.nvim_exec_autocmds("FocusGained", {})]], note = "the focus comes here" },
    { wait = [[_G.t.shows("text")]], timeout = 10000, note = "the tab shows this one's document" },
    { keys = "Goafter the crash<Esc>" },
    { wait = [[_G.t.shows("after the crash")]], timeout = 10000, note = "and follows its edits" },
    { lua = [[_G.page("toggle", "3:1", "&doc=" .. require("lib.nvim.uri").encode(_G.t.doc(), "rfc2396"))]] },
    { wait = [[_G.buf_has("- [x] first task")]], timeout = 5000, note = "a tick lands here now" },
    { wait = [[_G.instances() == 1]], timeout = 15000, note = "the relay forgets the dead one (idle timeout 5 s)" },
    { expect = [[_G.holds(3000, "_G.t.last(2) == nil")]], timeout = 6000, note = "and goes on" },
    { expect = [[#_G.browser() == 1]], note = "still one tab" },

    { lua = [[_G.session_port = vim.g.mdview_server_port]] },
    { keys = ":MDView stop<CR>", note = "the last one leaves" },
    { wait = [[_G.t.last(2) ~= nil]], timeout = 10000, note = "the tab is told to close" },
    { wait = [[not _G.listening(_G.session_port)]], timeout = 10000, note = "the relay ends" },
    { expect = [[_G.shared.read_discovery() == nil]], note = "and takes its discovery file with it" },
  },
}
