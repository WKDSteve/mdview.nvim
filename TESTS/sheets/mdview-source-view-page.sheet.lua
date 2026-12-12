-- The source view in a real page (task mdview.nvim/schalter-im-browser-gerenderte-ansicht-und): the editor child runs
-- mdview with the relay and the client bundle of this checkout, a real Chromium opens the page, and the sheet switches
-- between rendered view and source by :MDView source, button and key, types in the buffer, and checks that the private
-- block stays blurred and that the reading position stays.
--   testing sheets step mdview.source-view-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client" })
local lines = { "# Source", "", "some **bold** text", "", "```private", "secret", "```", "" }
for i = 1, 80 do
  lines[#lines + 1] = "## Part " .. i
  lines[#lines + 1] = ""
  lines[#lines + 1] = "body of part " .. i
  lines[#lines + 1] = ""
end
vim.fn.writefile(lines, _G.fixture .. "/doc.md")
assert(_G.open_doc())]]

local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

local SOURCE = "document.getElementById('mdview-root').classList.contains('mdview-source-view')"
local LINE = "document.querySelector('.mdview-src-line[data-line=\"%d\"]')"
-- The element at the top of the viewport belongs to "Part 40", in either view.
local AT_PART_40 = [[(() => {
  const root = document.getElementById('mdview-root');
  const top = root.getBoundingClientRect().top;
  const first = Array.from(root.querySelectorAll('[data-sourcepos]'))
    .find(el => el.getBoundingClientRect().height > 0 && el.getBoundingClientRect().bottom > top + 1);
  return /Part 40|body of part 39/.test(first.textContent);
})()]]
local SCROLL_TO_PART_40 = [[(() => {
  const h = Array.from(document.querySelectorAll('h2')).find(e => e.textContent === 'Part 40');
  const root = document.getElementById('mdview-root');
  root.scrollTop += h.getBoundingClientRect().top - root.getBoundingClientRect().top;
  return true;
})()]]
local function click(label)
  return (
    "(Array.from(document.querySelectorAll('.mdview-view-switch button'))"
    .. ".find(b => b.textContent === '%s').click(), true)"
  ):format(label)
end
local KEY = [[(document.dispatchEvent(new KeyboardEvent('keydown',
  { code: 'KeyS', altKey: true, shiftKey: true, bubbles: true })), true)]]

return {
  id = "mdview.source-view-page",
  title = "mdview: the page switches between rendered view and Markdown source and keeps private blocks blurred",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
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
    { on = "page", open = "${link}" },
    {
      on = "page",
      wait = "!!document.querySelector('.mdview-view-switch') && !!document.querySelector('h2')",
      timeout = 15000,
    },
    {
      on = "page",
      expect = [[document.querySelector('.mdview-copy-button').getBoundingClientRect().right
        <= document.querySelector('.mdview-view-switch').getBoundingClientRect().left]],
      note = "the switch sits beside the Copy button, not on it",
    },
    { on = "page", expect = SCROLL_TO_PART_40, note = "read further down" },
    { on = "editor", keys = ":MDView source on<CR>", note = "switch from Neovim" },
    { on = "page", wait = SOURCE, timeout = 10000 },
    { on = "page", expect = AT_PART_40, note = "the same place is on top" },
    { on = "page", expect = LINE:format(3) .. ".textContent === 'some **bold** text'", note = "unchanged Markdown" },
    {
      on = "page",
      expect = "getComputedStyle(" .. LINE:format(6) .. ".closest('[data-private]')).filter.startsWith('blur')",
      note = "the private line is blurred",
    },
    { on = "editor", lua = [[vim.api.nvim_buf_set_lines(0, 2, 3, false, { "typed _live_" })]] },
    {
      on = "page",
      wait = LINE:format(3) .. "?.textContent === 'typed _live_'",
      timeout = 10000,
      note = "typing shows up in the source view",
    },
    { on = "page", expect = click("Rendered"), note = "back by the button" },
    {
      on = "page",
      wait = "!" .. SOURCE .. " && !!document.querySelector('em')",
      timeout = 10000,
      note = "and rendered too",
    },
    { on = "page", expect = KEY, note = "Alt+Shift+S" },
    { on = "page", wait = SOURCE, timeout = 5000 },
    { on = "page", open = "${link}", note = "load the page again" },
    {
      on = "page",
      wait = SOURCE .. " && !!document.querySelector('.mdview-src-line')",
      timeout = 15000,
      note = "a reload keeps the choice",
    },
    { on = "editor", keys = ":MDView source toggle<CR>" },
    { on = "page", wait = "!" .. SOURCE, timeout = 10000 },
    { on = "editor", keys = ":MDView edit on<CR>" },
    {
      on = "page",
      wait = "document.getElementById('mdview-root').classList.contains('mdview-edit')",
      timeout = 10000,
    },
    { on = "page", open = "${link}", note = "a tab with block editing on boots" },
    { on = "page", wait = "!!document.querySelector('h2')", timeout = 15000 },
  },
}
