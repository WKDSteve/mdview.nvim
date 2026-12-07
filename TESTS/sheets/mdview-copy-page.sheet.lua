-- Copying out of the preview, in a real page (task mdview.nvim/kopieren-aus-mdview-nach-servicenow-ergibt-eine-einzige):
-- the editor child runs mdview with the relay and the client bundle of this checkout, a real Chromium opens the page,
-- and the sheet reads what the two menu entries and a Ctrl+C would put on the clipboard. The clipboard itself is not
-- touched: `navigator.clipboard` is replaced in the page and the copy event gets a recording clipboardData, so a run
-- never overwrites what the user copied. Pasting into the target application stays a manual check.
--   testing sheets step mdview.copy-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client" })
vim.fn.writefile({
  "# Copy", "", "first line", "second line", "", "- item [KB](https://example.com)", "",
  "```sh", "ls", "  -l", "```", "", "```private", "secret", "```",
}, _G.fixture .. "/doc.md")
assert(_G.open_doc())]]

-- The URL the stand-in browser was asked to open (the last call): the page of the running session.
local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

local RECORD = [[(navigator.clipboard.write = async items => {
  const got = {};
  for (const type of items[0].types) got[type] = await (await items[0].getType(type)).text();
  window.got = got;
}, navigator.clipboard.writeText = async text => { window.got = { 'text/plain': text }; }, true)]]

local function pick(format)
  return (
    "(window.got = null, document.querySelector('.mdview-copy-button').click(), "
    .. "document.querySelector('[data-format=\"%s\"]').click(), true)"
  ):format(format)
end

local CTRL_C = [[(() => {
  const got = {};
  getSelection().selectAllChildren(document.body);
  const ev = new Event('copy', { bubbles: true, cancelable: true });
  Object.defineProperty(ev, 'clipboardData', { value: { setData: (t, v) => { got[t] = v; } } });
  document.body.dispatchEvent(ev);
  window.got = got;
  return ev.defaultPrevented;
})()]]

-- Line breaks, the link target, the indented code, and nothing of the blurred block.
local TEXT =
  [[window.got['text/plain'] === 'Copy\n\nfirst line\nsecond line\n\n- item KB (https://example.com)\n\nls\n  -l']]
local HTML = [[(h => /first line<br>\s*second line/.test(h) && h.includes('href="https://example.com"')
  && !/secret|data-|<span/.test(h))(window.got['text/html'])]]

return {
  id = "mdview.copy-page",
  title = "mdview: rich text, plain text and Ctrl+C out of a real page keep the line breaks",
  task = "mdview.nvim/kopieren-aus-mdview-nach-servicenow-ergibt-eine-einzige",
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
  steps = {
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with the relay and the client of this checkout" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", lua = [[assert(require("mdview").open())]], timeout = 30000 },
    { on = "editor", wait = [[#_G.browser() >= 1]], timeout = 10000, note = "it asked a browser to open the page" },
    { on = "editor", lua = LINK, as = "link", note = "the page of the session" },
    { on = "page", open = "${link}", note = "a real page opens it" },
    {
      on = "page",
      wait = "document.body.innerText.includes('second line') && !!document.querySelector('.mdview-copy-button')",
      timeout = 15000,
      note = "the document and the Copy button are there",
    },
    { on = "page", expect = RECORD },
    { on = "page", expect = pick("rich"), note = "Copy as rich text" },
    { on = "page", wait = "!!window.got", timeout = 5000 },
    { on = "page", expect = TEXT, note = "the plain part keeps the lines" },
    { on = "page", expect = HTML, note = "the HTML part keeps lines and link, without the private block" },
    { on = "page", expect = pick("plain"), note = "Copy as plain text" },
    { on = "page", wait = "!!window.got", timeout = 5000 },
    { on = "page", expect = TEXT },
    { on = "page", expect = CTRL_C, note = "select all and copy: the page handles it" },
    { on = "page", expect = TEXT },
    { on = "page", expect = HTML },
  },
}
