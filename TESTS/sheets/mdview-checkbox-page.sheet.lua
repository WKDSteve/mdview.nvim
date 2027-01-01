-- A real click on the task boxes of an ordered list and of a quote (task
-- mdview.nvim/klick-auf-eine-checkbox-wirkt-nicht-in-nummerierten-listen): a Chromium clicks the box in `1. [ ]`,
-- `1) [ ]` and `> - [ ]`, and after each click the whole text is compared, so that a click may change one character only.
-- * with Neovim: the click comes back over the relay's /toggle queue and edits the buffer (inbound_poll.lua), which is
--   saved a moment later
-- * `:MDView standalone`: the relay itself writes the file (native/server/internal/source/toggle.go)
-- Which lines are a task at all is the case list of toggle_spec.lua and toggle_test.go.
--   testing sheets step mdview.checkbox-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({ web_root = vim.fn.getcwd() .. "/dist/client" })
function _G.tasks(title, dot, paren, quote)
  return {
    "# " .. title, "", "1. [" .. dot .. "] dot", "", "text", "", "1) [" .. paren .. "] paren", "",
    "> - [" .. quote .. "] quote", "", "- [ ] never clicked",
  }
end
function _G.buf_is(...)
  return vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), _G.tasks(...))
end
function _G.file_is(name, ...)
  return vim.deep_equal(vim.fn.readfile(_G.fixture .. "/" .. name), _G.tasks(...))
end
vim.fn.writefile(_G.tasks("Session", " ", " ", " "), _G.fixture .. "/doc.md")
vim.fn.writefile(_G.tasks("Alone", " ", " ", " "), _G.fixture .. "/alone.md")
assert(_G.open_doc())]]

-- The URL the stand-in browser was asked to open (the last call): the page of the running session.
local LINK = [[for i = #_G.browser(), 1, -1 do
  for _, a in ipairs(_G.browser()[i].argv) do
    local url = a:match("(https?://[^%s\"]+)")
    if url then return url end
  end
end]]

local ALONE_LINK = [[for _, m in ipairs(_G.msgs) do
  _G.alone_pid = _G.alone_pid or tonumber(m.msg:match("standalone preview started %(pid (%d+)%)"))
  local url = m.msg:match("Open: (http://%S+)")
  if url then return url end
end]]

-- Another delimiter starts another list, so each of the two has an <ol> of its own.
local DOT = "#mdview-root ol:nth-of-type(1) > li > input[type=checkbox]"
local PAREN = "#mdview-root ol:nth-of-type(2) > li > input[type=checkbox]"
local QUOTE = "#mdview-root blockquote li > input[type=checkbox]"

local function shows(title)
  return {
    on = "page",
    wait = ("document.querySelector('#mdview-root h1')?.textContent.includes('%s') "):format(title)
      .. "&& document.querySelectorAll('#mdview-root li > input[type=checkbox]:not(:disabled)').length === 4",
    timeout = 15000,
    note = "the page shows the document with its four boxes",
  }
end

local function click(box, note)
  return { on = "page", click = box, note = note }
end

local function editor(wait, note)
  return { on = "editor", wait = wait, timeout = 10000, note = note }
end

return {
  id = "mdview.checkbox-page",
  title = "mdview: a click on the box of `1. [ ]`, `1) [ ]` and `> - [ ]` changes that one character",
  task = "mdview.nvim/klick-auf-eine-checkbox-wirkt-nicht-in-nummerierten-listen",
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
    shows("Session"),
    click(DOT, "tick `1. [ ]`"),
    editor([[_G.buf_is("Session", "x", " ", " ")]], "that one character changed in the buffer"),
    click(PAREN, "tick `1) [ ]`"),
    editor([[_G.buf_is("Session", "x", "x", " ")]], "and this one"),
    click(QUOTE, "tick `> - [ ]`"),
    editor([[_G.buf_is("Session", "x", "x", "x")]], "and this one"),
    click(DOT, "untick `1. [x]`"),
    editor([[_G.buf_is("Session", " ", "x", "x")]], "the way back works too"),
    editor([[_G.file_is("doc.md", "Session", " ", "x", "x")]], "the file on disk has the same text"),
    { on = "editor", keys = ":MDView stop<CR>" },

    { on = "editor", lua = [[vim.cmd.edit(vim.fn.fnameescape(_G.fixture .. "/alone.md"))]] },
    { on = "editor", keys = ":MDView standalone --no-browser<CR>", note = "a preview without Neovim behind it" },
    editor([[_G.heard("[mdview] standalone preview started (pid ")]], "its relay was started"),
    { on = "editor", lua = ALONE_LINK, as = "alone", note = "the URL it names" },
    {
      on = "editor",
      wait = [[_G.listening(tonumber(("${alone}"):match("localhost:(%d+)")))]],
      timeout = 5000,
      note = "the relay serves the preview",
    },
    { on = "page", open = "${alone}" },
    shows("Alone"),
    click(DOT, "tick `1. [ ]`"),
    editor([[_G.file_is("alone.md", "Alone", "x", " ", " ")]], "that one character changed in the file"),
    click(PAREN, "tick `1) [ ]`"),
    editor([[_G.file_is("alone.md", "Alone", "x", "x", " ")]], "and this one"),
    click(QUOTE, "tick `> - [ ]`"),
    editor([[_G.file_is("alone.md", "Alone", "x", "x", "x")]], "and this one"),
    { on = "editor", lua = [[vim.uv.kill(_G.alone_pid, "sigterm")]], note = "end the detached relay" },
  },
}
