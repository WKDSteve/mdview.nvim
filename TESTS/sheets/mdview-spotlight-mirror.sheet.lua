-- The spotlight mirror with the real spotlight.nvim (task mdview.nvim/spotlight-mirror-live-check): the e2e test
-- `TESTS/browser/spotlight_mirror.e2e.mjs` covers the relay and the page; here the Neovim side is real. spotlight.nvim
-- marks a token, mdview reads it on `User SpotlightChanged` and posts it, the real relay of this checkout hands it to
-- a tab stand-in (TESTS/sheets/tab_standin.mjs), which shows what a tab gets:
-- * a mark arrives within about a second, with the token and the color spotlight.nvim gave it
-- * a second mark, a removal and a clear change what the tab holds
-- * a colorscheme that changes spotlight's colors sends the new color
-- * `:MDView spotlight off` sends the empty state
-- * the cursor band (`cursor_marker = "line"`) follows j and k: the tab gets the line of the cursor
-- How the colors look on the page and how the lag feels stay a hand run.
-- below .deps/ in CI, else beside the checkout
local SPOT =
  [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)("spotlight.nvim")]]

return {
  id = "mdview.spotlight-mirror",
  title = "mdview: spotlight.nvim's marks reach the tab in their colors, and the cursor band follows j/k",
  task = "mdview.nvim/spotlight-mirror-live-check",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_binary() ~= nil]],
      reason = "the relay of this checkout is not built (node scripts/build-go.mjs)",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
    {
      lua = "vim.uv.fs_stat(" .. SPOT .. ") ~= nil",
      reason = "no checkout of spotlight.nvim in .deps/ or beside this one",
    },
  },
  steps = {
    {
      lua = "vim.opt.rtp:prepend(" .. SPOT .. ")" .. [[
      _G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ browser = { browser_autostart = false, cursor_marker = "line", scroll_sync = true } })
      require("spotlight").setup({})
      _G.got = {}
      -- The newest spotlight state the tab holds, decoded; nil before the first one.
      _G.spot = function()
        for i = #_G.got, 1, -1 do
          local t = _G.got[i].text
          if t and t:find('"type":"spotlight"', 1, true) then return vim.json.decode(t) end
        end
      end
      _G.terms = function()
        local s = _G.spot()
        if not s then return "" end
        local out = {}
        for _, it in ipairs(s.items) do out[#out + 1] = it.text end
        table.sort(out)
        return table.concat(out, ",")
      end
      -- The color the tab holds for a token, and the one spotlight.nvim has for it now.
      _G.tab_bg = function(term)
        local s = _G.spot()
        for _, it in ipairs(s and s.items or {}) do
          if it.text == term then
            for _, c in ipairs(s.colors) do if c.slot == it.slot then return c.bg end end
          end
        end
      end
      _G.nvim_bg = function(term)
        local slot
        for _, it in ipairs(require("spotlight").spotlights({ whole_file = true })) do
          if it.text == term then slot = it.slot end
        end
        for _, c in ipairs(require("spotlight").colors()) do if c.slot == slot then return c.bg end end
      end]],
      timeout = 30000,
      note = "spotlight.nvim and the real relay, the cursor band on",
    },
    { expect = [[_G.open_doc()]], note = "the Markdown document is open" },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { lua = [[assert(require("mdview").open())]], timeout = 30000 },
    {
      lua = [[_G.tab = _G.relay.join_tab(require("mdview.core.state").get_preview_key(),
        function(msg) _G.got[#_G.got + 1] = msg end)]],
      timeout = 30000,
      note = "a tab stand-in joins the room of doc.md",
    },
    { wait = [[#_G.got > 0]], timeout = 10000, note = "the tab got the document" },

    { lua = [[_G.t0 = vim.uv.hrtime(); require("spotlight").add("first")]], note = "mark a token" },
    { wait = [[_G.terms() == "first"]], timeout = 5000, note = "the tab holds it" },
    {
      measure = [[(vim.uv.hrtime() - _G.t0) / 1e6]],
      name = "spotlight mark to the tab",
      unit = "ms",
      max = 1500,
      note = "within about a second",
    },
    {
      expect = [[_G.tab_bg("first") ~= nil and _G.tab_bg("first") == _G.nvim_bg("first")]],
      note = "in the color spotlight.nvim gave it",
    },
    { lua = [[require("spotlight").add("Beta")]] },
    { wait = [[_G.terms() == "Beta,first"]], timeout = 5000, note = "a second mark joins it" },
    { lua = [[require("spotlight").remove("first")]] },
    { wait = [[_G.terms() == "Beta"]], timeout = 5000, note = "a removed one goes" },

    {
      lua = [[_G.old_bg = _G.tab_bg("Beta")
      vim.o.background = vim.o.background == "dark" and "light" or "dark"
      vim.cmd.colorscheme(vim.g.colors_name or "default")]],
      note = "another background and a colorscheme run",
    },
    { lua = [[vim.wait(800)]], timeout = 5000 },
    {
      expect = [[_G.tab_bg("Beta") == _G.nvim_bg("Beta")]],
      note = "the tab holds the color spotlight.nvim has now (a new one if the scheme changed it)",
    },

    { lua = [[require("spotlight").clear()]] },
    { wait = [[_G.spot() ~= nil and #_G.spot().items == 0]], timeout = 5000, note = "a clear empties the tab" },
    { lua = [[require("spotlight").add("second")]] },
    { wait = [[_G.terms() == "second"]], timeout = 5000 },
    { keys = ":MDView spotlight off<CR>" },
    { wait = [[_G.spot() ~= nil and #_G.spot().items == 0]], timeout = 5000, note = "off sends the empty state" },

    -- the cursor band: j and k send the line of the cursor (the scroll ping, "<line>/<total>")
    {
      lua = [[vim.api.nvim_win_set_cursor(0, { 1, 0 })
      _G.ping = function()
        for i = #_G.got, 1, -1 do
          local l = (_G.got[i].text or ""):match("^(%d+)/%d+")
          if l then return tonumber(l) end
        end
      end]],
    },
    { keys = "jj" },
    { wait = [[_G.ping() == 3]], timeout = 5000, note = "j j: the tab gets line 3" },
    { keys = "k" },
    {
      wait = [[_G.ping() == 2]],
      timeout = 5000,
      note = "k at once after the ping of line 3: line 2 still arrives (the end of a burst is sent)",
    },
    { keys = "G" },
    { wait = [[_G.ping() == vim.api.nvim_buf_line_count(0)]], timeout = 5000, note = "a jump: the last line" },
    { lua = [[_G.tab:kill(9)]] },
  },
}
