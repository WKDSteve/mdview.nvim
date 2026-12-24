-- The preview goes to the user's default browser through the OS opener (`open_mode = "default"`, the default): what
-- `xdg-open` is called with, and `:MDView write` without a session, which starts the preview with the editor on.
-- Linux only: there the opener is a program on the PATH, which a recording stand-in can take the place of. On Windows it
-- is rundll32.exe and on macOS `open` with the URL handled by the system: a sheet would open a real browser.
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- Left by hand: that the tab comes up, and that the focus goes back to Neovim (`focus = "nvim"`; on Linux the window
-- manager decides that, mdview does nothing for it).
return {
  id = "mdview.open-default",
  title = "mdview: the default browser's opener gets the URL once, :MDView write without a session starts the preview",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "xdg-open" },
  requires = {
    {
      lua = [[vim.fn.has("win32") == 0 and vim.fn.has("mac") == 0]],
      reason = "the OS opener of Windows and macOS cannot be replaced by a stand-in",
    },
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_kind() ~= nil]],
      reason = "neither the relay of this checkout nor node for its stand-in",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
  },
  steps = {
    {
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ either = true, browser = { open_mode = "default", cursor_marker = "line" } })
      _G.calls = function() return require("testing.fake_programs").read(vim.env.TESTING_FAKES, "xdg-open") end]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.calls() == 1]], timeout = 15000, note = "xdg-open is called" },
    {
      expect = [[(function()
        local argv = _G.calls()[1].argv
        local url = argv[#argv]
        return url:find(("^http://localhost:%d/%%?key="):format(vim.g.mdview_server_port)) ~= nil
          and not url:find("%s") and require("lib.nvim.uri").decode(url:match("key=([^&]+)")) == _G.at("doc.md")
      end)()]],
      note = "with the URL of the document",
    },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000 },
    { expect = [[_G.holds(500, "#_G.calls() == 1")]], note = "once" },
    { keys = ":MDView stop<CR>" },
    {
      wait = [[(_G.t.last(2) ~= nil) and not _G.listening(_G.port)]],
      timeout = 5000,
      note = "stop asks the tab to close",
    },

    { keys = ":MDView write<CR>", note = "write mode without a session" },
    { wait = [[_G.relay_ready() and #_G.calls() == 2]], timeout = 15000, note = "starts the preview" },
    {
      expect = [[(function()
        local argv = _G.calls()[2].argv
        return argv[#argv]:find("&cursor=caret", 1, true) ~= nil and argv[#argv]:find("&edit=1", 1, true) ~= nil
      end)()]],
      note = "with the caret and the block editor on",
    },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000 },
    { keys = "4G05l" },
    {
      wait = [[(_G.t.last(1) or { text = "" }).text:find("^4/%d+/[%d.]+/5$") ~= nil]],
      timeout = 5000,
      note = "the caret's place",
    },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
  },
}
