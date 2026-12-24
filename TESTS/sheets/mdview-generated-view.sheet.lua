-- A generated view (docs/FEATURES, `require("mdview").open({ render = ... })`) with one tab, from Neovim to the tab:
-- how long `refresh()` takes, a click for `on_click`, the way between a file and the view (the page's Back and Forward
-- send the name they want to /nav), and what the tab says after the view's buffer is wiped.
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- The measured time is that of one refresh() after a pause, until the text is at the tab (not drawn): a few
-- milliseconds on an idle machine, 0.2 s is what a user should never notice. The limit is far above both: a busy
-- machine must not turn the sheet red.
-- Not here: that the page draws it, and that the browser's Back button sends that name (TESTS/client/history.test.ts,
-- TESTS/browser/generated_view.e2e.mjs).
return {
  id = "mdview.generated-view",
  title = "mdview: a generated view refreshes, takes clicks, swaps with a file and says when it was closed",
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
      _G.value, _G.clicks = "value 0", {}
      _G.name = "sheet://view.md"
      -- The milliseconds from refresh() until the tab has the new rendering.
      _G.refresh_ms = function()
        _G.quiet(_G.t)
        _G.value = "value " .. (tonumber(_G.value:match("%d+")) + 1)
        local t0 = vim.uv.hrtime()
        assert(require("mdview").refresh(_G.view))
        assert(vim.wait(10000, function() return _G.t.shows(_G.value) end, 5), "the rendering never came")
        return (vim.uv.hrtime() - t0) / 1e6
      end]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000 },
    {
      lua = [[vim.cmd("enew")
      _G.view = vim.api.nvim_get_current_buf()
      assert(require("mdview").open({
        name = _G.name,
        render = function() return { "# View", "", "[item](item/3)", "", _G.value } end,
        on_click = function(target, ctx) _G.clicks[#_G.clicks + 1] = target .. " in " .. ctx.name end,
      }))]],
      timeout = 30000,
      note = "open a generated view",
    },
    { wait = [[_G.t.shows("value 0") and _G.t.doc() == _G.name]], timeout = 10000, note = "the tab shows it" },
    { expect = [[#_G.browser() == 1]], note = "no second tab" },
    {
      measure = [[_G.refresh_ms()]],
      name = "refresh() until the tab has it",
      unit = "ms",
      max = 3000,
      runs = 5,
      timeout = 60000,
    },
    { lua = [[_G.page("nav", "item/3")]], note = "a click on the view's link" },
    { wait = [[#_G.clicks == 1]], timeout = 5000 },
    { expect = [[_G.clicks[1] == "item/3 in " .. _G.name]], note = "goes to on_click" },
    { expect = [[not _G.heard("file not found") and vim.api.nvim_get_current_buf() == _G.view]] },

    { lua = [[_G.page("nav", _G.at("doc.md"))]], note = "Back: the page asks for the file it showed before" },
    { wait = [[vim.api.nvim_buf_get_name(0) == _G.at("doc.md")]], timeout = 5000 },
    { wait = [[_G.t.shows("text") and _G.t.doc() == _G.at("doc.md")]], timeout = 10000, note = "the tab shows it" },
    { lua = [[_G.page("nav", _G.name)]], note = "Forward: it asks for the view" },
    { wait = [[vim.api.nvim_get_current_buf() == _G.view]], timeout = 5000 },
    { wait = [[_G.t.shows(_G.value) and _G.t.doc() == _G.name]], timeout = 10000, note = "the tab shows the view" },
    { expect = [[#_G.browser() == 1]], note = "still one tab" },

    { lua = [[vim.cmd("enew"); assert(_G.quiet(_G.t))]], timeout = 8000, note = "leave the view for an empty buffer" },
    { lua = [[vim.cmd("bwipeout " .. _G.view)]], note = "wipe the view's buffer" },
    { wait = [[_G.t.shows("view.md` was closed in Neovim._")]], timeout = 10000, note = "the tab says so" },
    { expect = [[require("mdview").refresh(_G.view) == false]], note = "a late refresh() does nothing" },
    { expect = "_G.holds(500, [[_G.t.shows('was closed in Neovim._')]])", note = "and the notice stays" },
    { lua = [[_G.edit("doc.md")]] },
    {
      wait = [[_G.t.shows("text") and _G.t.doc() == _G.at("doc.md")]],
      timeout = 10000,
      note = "a file takes its place",
    },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
  },
}
