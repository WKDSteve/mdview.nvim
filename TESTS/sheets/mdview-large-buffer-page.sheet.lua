-- A large unsaved buffer is rendered by the real page, to its last line (task
-- mdview.nvim/browser-blatt-grosser-puffer-im-echten-tab-gerendert; mdview-large-buffer only reads the bytes a tab
-- gets). The editor child runs mdview with the relay and the client bundle of this checkout, the buffer gets about
-- 3 MB of Markdown it never saved, and a real Chromium opens the page. The two `measure` steps say how long the tab
-- takes: from the navigation to the last block, and from a typed line to its block.
--   testing sheets run --sheet mdview.large-buffer-page --root .
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client" })
assert(_G.open_doc())]]

-- Headings and paragraphs of their own, so the page has many blocks and not one huge paragraph.
local FILL = [[
local lines = {}
local row = ("lorem ipsum dolor sit amet "):rep(4)
for part = 1, 2700 do
  lines[#lines + 1] = "## Part " .. part
  lines[#lines + 1] = ""
  for i = 1, 10 do
    lines[#lines + 1] = ("%d.%d %s"):format(part, i, row)
    lines[#lines + 1] = ""
  end
end
lines[#lines + 1] = "END-OF-THE-LARGE-BUFFER"
vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
assert(vim.bo.modified and #table.concat(lines, "\n") > 3000000, "not an unsaved buffer above 3 MB")]]

local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

-- The last paragraph: the cursor marker may follow it in the DOM.
local LAST = "Array.from(document.querySelectorAll('#mdview-root p')).at(-1)?.textContent"

return {
  id = "mdview.large-buffer-page",
  title = "mdview: the page renders a 3 MB unsaved buffer to its last line",
  task = "mdview.nvim/browser-blatt-grosser-puffer-im-echten-tab-gerendert",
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
    { on = "editor", wait = [[#_G.browser() >= 1]], timeout = 10000 },
    { on = "editor", lua = LINK, as = "link" },
    { on = "editor", lua = FILL, timeout = 30000, note = "about 3 MB of Markdown in the buffer, not saved" },
    { on = "page", open = "${link}" },
    {
      on = "page",
      wait = LAST .. " === 'END-OF-THE-LARGE-BUFFER'",
      timeout = 30000,
      note = "the last line of the buffer is the last block of the page",
    },
    {
      on = "page",
      measure = "performance.now()",
      name = "navigation to the last block of 3 MB",
      unit = "ms",
    },
    {
      on = "page",
      expect = "document.querySelectorAll('#mdview-root h2').length === 2700",
      note = "and every part before it",
    },
    {
      on = "page",
      expect = [[(() => {
        const root = document.getElementById('mdview-root');
        new MutationObserver((_, o) => {
          if (Array.from(root.querySelectorAll('p')).at(-1)?.textContent === 'typed at the very end') {
            window.__typed = performance.now();
            o.disconnect();
          }
        }).observe(root, { childList: true, subtree: true });
        window.__before = performance.now();
        return true;
      })()]],
      note = "watch for the next line",
    },
    { on = "editor", keys = "Go<CR>typed at the very end<Esc>", note = "type one line at the end" },
    { on = "page", wait = "window.__typed !== undefined", timeout = 30000, note = "the typed line is rendered" },
    {
      on = "page",
      measure = "window.__typed - window.__before",
      name = "typing to the rendered line at 3 MB",
      unit = "ms",
    },
    { on = "editor", keys = ":MDView stop<CR>", note = "stop the preview" },
    { on = "editor", wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
  },
}
