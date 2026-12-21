-- A file changed by another program reaches its preview by itself, also when no window shows its buffer (task
-- mdview.nvim/vorschau-bleibt-nach-aenderungen-von-aussen-veraltet). The real relay of this checkout
-- (TESTS/sheets/_relay.lua); the two preview tabs are the stand-in TESTS/sheets/tab_standin.mjs joined to their
-- rooms over /ws. "new_tab" gives each document a room of its own; one of the two buffers is hidden.
return {
  id = "mdview.external-changes",
  title = "mdview: a file changed on disk reaches every preview, also of a hidden buffer",
  task = "mdview.nvim/vorschau-bleibt-nach-aenderungen-von-aussen-veraltet",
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
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ browser = { browser_autostart = false, behavior = "new_tab" } })
      _G.tabs = {}
      _G.join = function(name, key)
        local got = {}
        _G.tabs[name] = { got = got }
        _G.tabs[name].job = _G.relay.join_tab(key, function(msg) got[#got + 1] = msg end)
      end
      _G.saw = function(name, marker)
        for _, m in ipairs(_G.tabs[name].got) do
          if m.tail:find(marker, 1, true) then return true end
        end
        return false
      end
      -- Like another program: not through any buffer.
      _G.external = function(file, text)
        local f = assert(io.open(_G.fixture .. "/" .. file, "wb"))
        f:write(text .. "\n")
        f:close()
      end]],
      timeout = 30000,
      note = "the real relay, two tab stand-ins to come",
    },
    { expect = [[_G.open_doc()]], note = "doc.md is open" },
    { keys = ":MDView start<CR>", note = "start the preview" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    {
      lua = [[assert(require("mdview").open())
      _G.one = require("mdview.core.state").get_preview_key()
      _G.join("one", _G.one)]],
      timeout = 30000,
      note = "a tab for doc.md",
    },
    { wait = [[#_G.tabs.one.got > 0]], timeout = 10000, note = "it shows doc.md" },
    {
      lua = [[_G.external("two.md", "# Two")
      vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/two.md"))
      assert(require("mdview").open())
      _G.two_buf = vim.api.nvim_get_current_buf()
      _G.two = require("mdview.helper.normalize").path(vim.api.nvim_buf_get_name(0))
      _G.join("two", _G.two)]],
      timeout = 30000,
      note = "a tab for two.md",
    },
    { wait = [[#_G.tabs.two.got > 0]], timeout = 10000, note = "it shows two.md" },
    { lua = [[vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/doc.md"))]], note = "two.md is hidden now" },
    {
      lua = [[_G.external("two.md", "# Two\n\nCHANGED-HIDDEN")
      _G.external("doc.md", "# Alpha\n\nCHANGED-FRONT")]],
      note = "another program writes both files",
    },
    { wait = [[_G.saw("two", "CHANGED-HIDDEN")]], timeout = 8000, note = "the tab of the hidden buffer follows" },
    { wait = [[_G.saw("one", "CHANGED-FRONT")]], timeout = 8000, note = "and the one in front" },
    { expect = [[not vim.bo[_G.two_buf].modified]], note = "the hidden buffer was reloaded, not edited" },
    {
      lua = [[vim.api.nvim_buf_set_lines(_G.two_buf, 0, -1, false, { "# mine" })
      _G.external("two.md", "# theirs")]],
      note = "unsaved changes, then another program writes",
    },
    {
      wait = [[require("mdview.bindings.autocmds.auto_reload").is_stale(_G.two_buf)]],
      timeout = 8000,
      note = "the buffer is marked stale",
    },
    {
      expect = [[vim.api.nvim_buf_get_lines(_G.two_buf, 0, -1, false)[1] == "# mine"]],
      note = "and its own text is untouched",
    },
  },
}
