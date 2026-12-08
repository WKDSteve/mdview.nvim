-- The spotlight mirror end to end, with a real page (task mdview.nvim/spotlight-mirror-live-check): a sheet with two
-- targets (testing.nvim, engine "multi"). The editor child runs the real spotlight.nvim and mdview with the relay and
-- the client bundle of this checkout; the page target opens the URL mdview gave the browser stand-in in a real
-- Chromium. mdview-spotlight-mirror.sheet.lua checks what a tab is sent; here the page paints it:
-- * a token spotlight.nvim marks is painted in the page (CSS Custom Highlight API), in the color spotlight.nvim gave it
-- * a second mark joins it, a removed one goes, a clear empties the page
-- * after another background and colorscheme the page paints the color spotlight.nvim has now
-- * `:MDView spotlight off` clears the page
-- How the colors look next to the text stays a judgement (the picture).
--   testing sheets step mdview.spotlight-mirror-page --headed
-- below .deps/ in CI, else beside the checkout
local SPOT =
  [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)("spotlight.nvim")]]

local SETUP = "vim.opt.rtp:prepend("
  .. SPOT
  .. ")\n"
  .. [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client", browser = { browser_autostart = false } })
require("spotlight").setup({})
vim.fn.writefile({ "# Mirror", "", "The first token and Beta.", "", "A second line with first again." },
  _G.fixture .. "/doc.md")
assert(_G.open_doc())
-- The color spotlight.nvim has for a token now, as a page resolves it: "rgb(r, g, b)".
_G.rgb_of = function(term)
  local slot
  for _, it in ipairs(require("spotlight").spotlights({ whole_file = true })) do
    if it.text == term then slot = it.slot end
  end
  for _, c in ipairs(require("spotlight").colors()) do
    if c.slot == slot and type(c.bg) == "string" then
      local r, g, b = c.bg:match("^#(%x%x)(%x%x)(%x%x)$")
      return ("rgb(%d, %d, %d)"):format(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16))
    end
  end
end]]

-- The URL the stand-in browser was asked to open (the last call): the page of the running session.
local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

-- In the page: the texts painted by the spotlight highlights, sorted and joined; and the background a token is
-- painted in.
local HELPERS = [[(window.painted = () => {
  const out = [];
  if (typeof CSS === 'undefined' || !CSS.highlights) return '';
  for (const [name, h] of CSS.highlights) {
    if (!name.startsWith('spotlight')) continue;
    for (const r of h) if (r.startContainer.isConnected) out.push(r.toString());
  }
  return [...new Set(out)].sort().join(',');
}, window.paintedBg = t => {
  for (const [name, h] of CSS.highlights) {
    if (!name.startsWith('spotlight')) continue;
    for (const r of h) {
      if (r.startContainer.isConnected && r.toString() === t) {
        return getComputedStyle(document.querySelector('p'), '::highlight(' + name + ')').backgroundColor;
      }
    }
  }
  return '';
}, true)]]

return {
  id = "mdview.spotlight-mirror-page",
  title = "mdview: spotlight.nvim's marks are painted in a real page, in their colors",
  task = "mdview.nvim/spotlight-mirror-live-check",
  engine = "multi",
  targets = {
    editor = { engine = "rpc", size = { rows = 30, cols = 120 } },
    page = { engine = "browser", size = { rows = 600, cols = 1000 } },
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
    {
      lua = "vim.uv.fs_stat(" .. SPOT .. ") ~= nil",
      reason = "no checkout of spotlight.nvim in .deps/ or beside this one",
    },
  },
  steps = {
    { on = "editor", lua = SETUP, timeout = 30000, note = "spotlight.nvim, the relay and the client of this checkout" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", lua = [[assert(require("mdview").open())]], timeout = 30000 },
    { on = "editor", wait = [[#_G.browser() >= 1]], timeout = 10000, note = "it asked a browser to open the page" },
    { on = "editor", lua = LINK, as = "link", note = "the page of the session" },
    { on = "page", open = "${link}", note = "a real page opens it" },
    {
      on = "page",
      wait = "document.body.innerText.includes('second line')",
      timeout = 15000,
      note = "the document is there",
    },
    { on = "page", expect = HELPERS },
    { on = "page", expect = "window.painted() === ''", note = "nothing marked yet" },

    { on = "editor", lua = [[require("spotlight").add("first")]], note = "mark a token" },
    { on = "page", wait = "window.painted() === 'first'", timeout = 5000, note = "the page paints it" },
    { on = "editor", lua = [[return _G.rgb_of("first")]], as = "first_bg" },
    {
      on = "page",
      expect = "window.paintedBg('first') === '${first_bg}'",
      note = "in the color spotlight.nvim gave it",
    },
    { on = "editor", lua = [[require("spotlight").add("Beta")]] },
    { on = "page", wait = "window.painted() === 'Beta,first'", timeout = 5000, note = "a second mark joins it" },
    { on = "page", shot = "two-marks" },
    { on = "editor", lua = [[require("spotlight").remove("first")]] },
    { on = "page", wait = "window.painted() === 'Beta'", timeout = 5000, note = "a removed one goes" },

    {
      on = "editor",
      lua = [[vim.o.background = vim.o.background == "dark" and "light" or "dark"
      vim.cmd.colorscheme(vim.g.colors_name or "default")]],
      note = "another background and a colorscheme run",
    },
    { on = "editor", lua = [[vim.wait(800)]], timeout = 5000 },
    { on = "editor", lua = [[return _G.rgb_of("Beta")]], as = "beta_bg" },
    {
      on = "page",
      wait = "window.paintedBg('Beta') === '${beta_bg}'",
      timeout = 5000,
      note = "the page paints the color spotlight.nvim has now",
    },

    { on = "editor", lua = [[require("spotlight").clear()]] },
    { on = "page", wait = "window.painted() === ''", timeout = 5000, note = "a clear empties the page" },
    { on = "editor", lua = [[require("spotlight").add("second")]] },
    { on = "page", wait = "window.painted() === 'second'", timeout = 5000 },
    { on = "editor", keys = ":MDView spotlight off<CR>" },
    { on = "page", wait = "window.painted() === ''", timeout = 5000, note = "off clears the page" },
  },
  judge = {
    "the marks read well next to the text, in the colors of spotlight.nvim (picture two-marks)",
  },
}
