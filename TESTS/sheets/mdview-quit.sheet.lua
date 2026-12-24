-- Leaving Neovim with a preview open: the tab is told to close, no relay stays behind, and the next Neovim starts a new
-- preview. With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- Left by hand: that a real browser really closes the tab (it may keep one it did not open by script).
return {
  id = "mdview.quit",
  title = "mdview: quitting Neovim ends the relay and tells the tab to close",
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
      _G.relay.setup({ either = true })]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    {
      lua = [[-- A tab that outlives this Neovim and writes what it gets into a file.
      local log = vim.fn.stdpath("cache") .. "/sheet-tab.txt"
      vim.fn.mkdir(vim.fs.dirname(log), "p")
      local fd = assert(vim.uv.fs_open(log, "w", 420))
      vim.uv.spawn("node", {
        args = {
          vim.fn.getcwd() .. "/TESTS/sheets/tab_standin.mjs",
          tostring(vim.g.mdview_server_port),
          require("mdview.core.state").get_token(),
          _G.at("doc.md"),
        },
        stdio = { nil, fd, nil },
        detached = true,
      }, function() end)
      vim.fn.writefile({ tostring(vim.g.mdview_server_port) }, vim.fn.stdpath("cache") .. "/sheet-port.txt")
      _G.tab_log = function() return table.concat(vim.fn.readfile(log), "\n") end]],
      note = "a tab is open",
    },
    { wait = [[_G.tab_log():find("content", 1, true) ~= nil]], timeout = 10000, note = "and shows the document" },
    { restart = true, note = "quit Neovim, start it again" },
    {
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.old = tonumber(vim.fn.readfile(vim.fn.stdpath("cache") .. "/sheet-port.txt")[1])]],
      timeout = 30000,
    },
    { wait = [[not _G.listening(_G.old)]], timeout = 8000, note = "the relay is gone" },
    {
      expect = [[(function()
        local last = vim.fn.readfile(vim.fn.stdpath("cache") .. "/sheet-tab.txt")
        return vim.json.decode(last[#last]).kind == 2
      end)()]],
      note = "the last thing the tab got was the request to close",
    },
    { lua = [[_G.relay.setup({ either = true })]], timeout = 30000 },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() >= 1]], timeout = 15000, note = "a new preview starts" },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
  },
}
