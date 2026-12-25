-- `:MDView standalone` follows the file on disk: saves of the editor that started it, a change by another program, and
-- saves after that editor has quit (docs/standalone.md). The editor is a second Neovim, so it can quit; the tab is the
-- stand-in of TESTS/sheets/tab_standin.mjs. The relay is the real one: its watcher is what is checked.
-- Not here: that `standalone` without --no-browser opens the default browser (TESTS/CHECK.md).
return {
  id = "mdview.standalone-follows",
  feature = "mdview.standalone",
  title = "mdview: a standalone preview follows saves of its file, also after its Neovim has quit",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_binary() ~= nil]],
      reason = "the relay of this checkout is not built (node scripts/build-go.mjs)",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").setup({})
      _G.other = _G.second_nvim({})
      -- The document of this editor: the temp folder of the other one goes with it when it quits.
      _G.other.lua("_G.fixture = ...", _G.fixture)
      _G.doc = _G.at("doc.md")
      -- A save of the other editor: a line at the end, then :write.
      _G.save = function(line)
        _G.other.lua("vim.api.nvim_buf_set_lines(0, -1, -1, false, { '', ... }); vim.cmd('silent write')", line)
      end
      -- What another program does to the file.
      _G.append = function(line) vim.fn.writefile({ "", line }, _G.doc, "a") end
      -- The pid, the port, the room and the token, as the message names them.
      _G.started = function()
        for _, m in ipairs(_G.other.lua("return _G.msgs")) do
          local pid = m.msg:match("standalone preview started %(pid (%d+)%)")
          local port, key, token = m.msg:match("http://localhost:(%d+)/%?key=([^&%s]+)&token=([^&%s]+)")
          if pid and port then
            _G.pid, _G.key = tonumber(pid), require("lib.nvim.uri").decode(key)
            _G.session = { port = tonumber(port), token = require("lib.nvim.uri").decode(token) }
            return true
          end
        end
        return false
      end]],
      timeout = 30000,
      note = "a second Neovim with a saved document",
    },
    { expect = [[_G.other.lua("return _G.open_doc()")]] },
    { lua = [[_G.other.lua("vim.cmd('MDView standalone --no-browser')")]], note = "it starts a standalone preview" },
    { wait = [[_G.started()]], timeout = 15000 },
    { wait = [[_G.listening(_G.session.port)]], timeout = 10000 },
    { lua = [[_G.t = _G.tab(_G.key, _G.session)]], timeout = 30000, note = "the tab opens the URL it names" },
    { wait = [[_G.t.shows("text")]], timeout = 10000, note = "and shows the document" },
    { lua = [[_G.save("saved in the editor")]] },
    { wait = [[_G.t.shows("saved in the editor")]], timeout = 10000, note = "it follows a save" },
    {
      lua = [[_G.other.lua("vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'not saved' })")]],
      note = "a change that is not saved",
    },
    { expect = [[_G.holds(1500, "_G.t.shows('saved in the editor')")]], timeout = 5000, note = "is not shown" },
    { lua = [[_G.other.lua("vim.cmd('silent write')")]] },
    { wait = [[_G.t.shows("not saved")]], timeout = 10000, note = "until it is" },
    { lua = [[_G.append("written by another program")]] },
    { wait = [[_G.t.shows("written by another program")]], timeout = 10000 },

    {
      -- it may be gone before its answer is out ("Invalid channel"); whether it quit is what the next steps look at
      lua = [[pcall(_G.other.lua, "vim.schedule(function() vim.cmd('qa!') end)")]],
      note = "the editor quits",
    },
    { wait = [[_G.other.gone]], timeout = 10000 },
    { expect = [[_G.holds(1000, "_G.t.last(2) == nil")]], timeout = 5000, note = "the tab is not told to close" },
    { lua = [[_G.append("after the editor")]] },
    { wait = [[_G.t.shows("after the editor")]], timeout = 10000, note = "and still follows the file" },
    { lua = [[_G.t.job:kill(9)]] },
    { lua = [[vim.uv.kill(_G.pid, "sigterm")]], note = "end the relay as the message says" },
    { wait = [[not _G.listening(_G.session.port)]], timeout = 10000 },
  },
}
