-- The file dialog of the group bar in a real page, for the path and each of the buttons Tab, Split and Buffer: a click
-- opens the file, Neovim switches to it and the page shows it at once, the dialog closes; a Shift-click opens it in
-- the background, Neovim and the page stay where they are; a Ctrl-click shows it and leaves the dialog open. A preview
-- pinned to its document (:MDView pin) stays on it. The browser adapter is replaced by a recorder, as in
-- mdview-tabs-page.
--   testing sheets step mdview.file-dialog-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { open_mode = "default", behavior = "reuse", group_bar = true },
  experimental = { click_navigate = true },
})
_G.opened = {}
require("mdview.adapter.browser").open = function(url)
  _G.opened[#_G.opened + 1] = url
  return { open_mode = "default" }, nil
end
vim.o.hidden = true
for _, name in ipairs({ "doc", "row", "tab", "split", "buffer", "bg-row", "bg-tab", "bg-split", "bg-buffer", "last" }) do
  vim.fn.writefile({ "# Page " .. name, "", "text" }, ("%s/%s.md"):format(_G.fixture, name))
end
vim.cmd.cd(vim.fn.fnameescape(_G.fixture))
-- Where Neovim is: "<file> <tabpages> <windows of this tabpage>".
function _G.at()
  local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")
  return ("%s %d %d"):format(name, #vim.api.nvim_list_tabpages(), #vim.api.nvim_tabpage_list_wins(0))
end
assert(_G.open_doc())]]

local DIALOG_OPEN = "!!document.querySelector('#mdview-filepicker[open]')"
local EXPLORER = [[document.querySelector('#mdview-groupbar [data-href="mdview-tab:files"]')]]

local function heading(name)
  return ("document.querySelector('#mdview-root h1')?.textContent === 'Page %s'"):format(name)
end

local function listed(name)
  return (
    "[...document.querySelectorAll('#mdview-groupbar .mdview-bufitem button')]"
    .. ".some(b => b.textContent.trim().startsWith('%s.md'))"
  ):format(name)
end

-- (A sheet is data and loads without `ipairs`, hence the numeric loops below.)
local steps = {
  { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with a folder of Markdown files" },
  { on = "editor", keys = ":MDView start<CR>" },
  { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
  { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000, note = "the start opened the preview" },
  { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
  { on = "page", open = "${link}" },
  { on = "page", wait = heading("doc"), timeout = 15000 },
  { on = "page", wait = "!!" .. EXPLORER, timeout = 10000, note = "the group bar has the explorer icon" },
}
local function add(step)
  steps[#steps + 1] = step
end

local function open_dialog()
  add({ on = "page", expect = "(" .. EXPLORER .. ".click(), true)", note = "the explorer icon" })
  add({ on = "page", wait = DIALOG_OPEN, timeout = 10000 })
end

---@param name string the file
---@param where string|nil the button; nil: the path
---@param modifier string|nil a MouseEvent field
local function click(name, where, modifier)
  local selector = where and ('button[data-path="%s.md"][data-where="%s"]'):format(name, where)
    or ('button.mdview-filepicker-file[data-path="%s.md"]'):format(name)
  add({
    on = "page",
    expect = ("(document.querySelector('%s').dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true%s })), true)"):format(
      selector,
      modifier and (", " .. modifier .. ": true") or ""
    ),
    note = ("%s%s of %s.md"):format(modifier and (modifier .. " and ") or "", where or "path", name),
  })
end

--- Neovim is at `at` and the page shows `name`.
local function shown(name, at)
  add({ on = "editor", wait = ([[_G.at() == %q]]):format(at), timeout = 5000, note = "Neovim: " .. at })
  add({ on = "page", wait = heading(name), timeout = 5000, note = "the page shows " .. name .. ".md" })
end

-- A plain click: every place shows the file, the dialog closes.
local CLICKS = {
  { "row", nil, "row.md 1 1" },
  { "split", "split", "split.md 1 2" },
  { "tab", "tab", "tab.md 2 1" },
  { "buffer", "buffer", "buffer.md 2 1" },
}
for i = 1, #CLICKS do
  local case = CLICKS[i]
  open_dialog()
  click(case[1], case[2])
  shown(case[1], case[3])
  add({ on = "page", expect = "!" .. DIALOG_OPEN, note = "the dialog is closed" })
end

-- With Shift: in the background. The dialog stays, so it is opened once.
open_dialog()
local BACKGROUND = {
  { "bg-row", nil, "buffer.md 2 1" },
  { "bg-buffer", "buffer", "buffer.md 2 1" },
  { "bg-tab", "tab", "buffer.md 3 1" },
  { "bg-split", "split", "buffer.md 3 2" },
}
for i = 1, #BACKGROUND do
  local case = BACKGROUND[i]
  click(case[1], case[2], "shiftKey")
  add({ on = "editor", wait = ([[_G.at() == %q]]):format(case[3]), timeout = 5000, note = "Neovim: " .. case[3] })
  add({ on = "page", wait = listed(case[1]), timeout = 5000, note = "the bar lists the file" })
  add({ on = "page", expect = heading("buffer"), note = "the page stays on the document it showed" })
  add({ on = "page", expect = DIALOG_OPEN, note = "the dialog is still open" })
end

-- With Ctrl: as a click, but the dialog stays.
local KEPT = {
  { "row", nil, "row.md 3 2" },
  { "split", "split", "split.md 3 3" },
  { "tab", "tab", "tab.md 4 1" },
  { "buffer", "buffer", "buffer.md 4 1" },
}
for i = 1, #KEPT do
  local case = KEPT[i]
  click(case[1], case[2], "ctrlKey")
  shown(case[1], case[3])
  add({ on = "page", expect = DIALOG_OPEN, note = "the dialog is still open" })
end

-- Pinned: Neovim goes to the file, the preview holds its document.
add({ on = "editor", keys = ":MDView pin on<CR>" })
add({ on = "editor", wait = [[require("mdview.core.pin").is_pinned()]], timeout = 5000 })
click("last", "tab")
add({ on = "editor", wait = [[_G.at() == "last.md 5 1"]], timeout = 5000 })
add({ on = "page", wait = listed("last"), timeout = 5000 })
add({ on = "page", expect = heading("buffer"), note = "a pinned preview does not follow" })

return {
  id = "mdview.file-dialog-page",
  title = "mdview: a click in the file dialog shows the file, Shift opens it in the background, Ctrl keeps the dialog",
  task = "mdview.nvim/file-dialog-click-focuses-the-opened-file-shift-opens-in-the",
  engine = "multi",
  targets = {
    editor = { engine = "rpc", size = { rows = 30, cols = 120 } },
    page = { engine = "browser", size = { rows = 700, cols = 1000 } },
  },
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
}
