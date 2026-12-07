-- The cursor band in a real page, driven from a real editor (task mdview.nvim/spotlight-mirror-live-check): a sheet
-- with two targets (testing.nvim, engine "multi"). The editor child runs mdview with the relay of this checkout and the
-- client bundle of this checkout (dist/client); the browser it would open is the recording stand-in, whose URL the
-- page target opens in a real Chromium. Then j/k/G in the editor move the band in the page:
-- * the band sits on the code line the cursor is on, and stays one line high
-- * it follows a jump back to the heading
-- * in each of the five themes (github, dark-dimmed, tokyonight, catppuccin, plain) it is there over the code block,
--   and the sheet leaves a picture of each for the judgement
-- TESTS/browser/cursor_band*.e2e.mjs check the geometry with a scripted relay; here the pings come from Neovim. How the
-- band looks over a code background and whether its color suits a theme stay a judgement (the pictures).
--   testing sheets step mdview.cursor-band-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { cursor_marker = "line", scroll_sync = true },
})
vim.fn.writefile({
  "# Cursor band", "", "A paragraph before the code.", "",
  "```lua", "local alpha = 1", "local beta = 2", "local gamma = 3", "```", "",
  "last paragraph",
}, _G.fixture .. "/doc.md")
assert(_G.open_doc())]]

-- The URL the stand-in browser was asked to open (the last call): the page of the running session.
local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

-- In the page: whether the band covers the line of the code block that holds `t`, in the block's full width, one line
-- high.
local BAND_ON = [[(window.bandOn = t => {
  const bar = document.querySelector('.mdview-cursor-bar');
  const code = document.querySelector('pre code') || document.querySelector('pre');
  if (!bar || !code || getComputedStyle(bar).display === 'none') return false;
  const walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT);
  const nodes = [];
  let all = '';
  for (let n = walker.nextNode(); n; n = walker.nextNode()) { nodes.push({ n, at: all.length }); all += n.data; }
  const from = all.indexOf(t);
  if (from < 0) return false;
  const at = off => { const h = nodes.findLast(e => e.at <= off && off <= e.at + e.n.data.length); return [h.n, off - h.at]; };
  const range = document.createRange();
  range.setStart(...at(from));
  range.setEnd(...at(from + t.length));
  const box = range.getBoundingClientRect();
  const r = bar.getBoundingClientRect();
  const mid = (box.top + box.bottom) / 2;
  // a band, not a caret: as wide as the code block at least
  const wide = r.width >= 0.9 * code.getBoundingClientRect().width;
  return wide && r.top <= mid && mid <= r.bottom && r.height < 2 * box.height + 8;
}, true)]]

local function theme(name)
  return {
    {
      on = "page",
      expect = ("(u => (u.searchParams.set('theme', '%s'), location.href = u.href, true))(new URL(location.href))"):format(
        name
      ),
      note = "the page in the theme " .. name,
    },
    {
      on = "page",
      wait = ("new URLSearchParams(location.search).get('theme') === '%s' && document.body.innerText.includes('local beta')"):format(
        name
      ),
      timeout = 15000,
    },
    { on = "page", expect = BAND_ON },
    { on = "editor", keys = "k" },
    { on = "editor", keys = "j", note = "a ping of the line after the reload" },
    { on = "page", wait = "window.bandOn('local beta = 2')", timeout = 5000, note = "the band is over the code line" },
    { on = "page", shot = name },
  }
end

local steps = {
  { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with the relay and the client of this checkout" },
  { on = "editor", keys = ":MDView start<CR>" },
  { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
  { on = "editor", lua = [[assert(require("mdview").open())]], timeout = 30000 },
  { on = "editor", wait = [[#_G.browser() >= 1]], timeout = 10000, note = "it asked a browser to open the page" },
  { on = "editor", lua = LINK, as = "link", note = "the page of the session" },
  { on = "page", open = "${link}", note = "a real page opens it" },
  {
    on = "page",
    wait = "document.body.innerText.includes('local beta') && document.body.innerText.includes('last paragraph')",
    timeout = 15000,
    note = "the document is there",
  },
  { on = "page", expect = BAND_ON },
  { on = "editor", keys = "7G", note = "the cursor on `local beta = 2`" },
  { on = "page", wait = "window.bandOn('local beta = 2')", timeout = 5000, note = "the band is on that code line" },
  { on = "editor", keys = "j" },
  { on = "page", wait = "window.bandOn('local gamma = 3')", timeout = 5000, note = "j: the next code line" },
  { on = "editor", keys = "gg" },
  {
    on = "page",
    wait = "(b => !!b && (r => (h => r.top <= h.bottom && r.bottom >= h.top)(document.querySelector('h1')"
      .. ".getBoundingClientRect()))(b.getBoundingClientRect()))(document.querySelector('.mdview-cursor-bar'))",
    timeout = 5000,
    note = "gg: the band is on the heading",
  },
  { on = "editor", keys = "7G" },
}
-- (a sheet loads as data, without globals: no ipairs, no vim)
local THEMES = { "github", "dark-dimmed", "tokyonight", "catppuccin", "plain" }
for t = 1, #THEMES do
  local more = theme(THEMES[t])
  for i = 1, #more do
    steps[#steps + 1] = more[i]
  end
end

return {
  id = "mdview.cursor-band-page",
  title = "mdview: the cursor band in a real page follows the editor, in every theme",
  task = "mdview.nvim/spotlight-mirror-live-check",
  engine = "multi",
  targets = {
    editor = { engine = "rpc", size = { rows = 30, cols = 120 } },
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
  steps = steps,
  judge = {
    "code block line: the band is visible over the code background and the text stays readable (pictures per theme)",
    "color and opacity of the band are pleasant in github, dark-dimmed, tokyonight, catppuccin and plain",
  },
}
