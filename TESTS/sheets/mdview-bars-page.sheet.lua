-- The buffer and group bars and the new buffer from the Copy menu, in a real page: a click on a buffer switches
-- Neovim to it, a buffer with unsaved changes shows a dot, the × closes a saved buffer at once (the window shows the
-- alternate buffer), and closes a modified one only after a second click on "Discard?"; "Open in a new Neovim buffer"
-- shows it in the current window, "Open in a new Neovim tab" in a tab of its own. The browser adapter is replaced by a
-- recorder, as in mdview-tabs-page. A buffer moved in one preview (Alt+ArrowLeft, a pointer drag) moves in Neovim's
-- order and in a second preview of the same session.
--   testing sheets step mdview.bars-page --headed
local SETUP = [[
_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
_G.relay.setup({
  web_root = vim.fn.getcwd() .. "/dist/client",
  browser = { open_mode = "default", behavior = "reuse" },
  experimental = { click_navigate = true },
})
_G.opened = {}
require("mdview.adapter.browser").open = function(url)
  _G.opened[#_G.opened + 1] = url
  return { open_mode = "default" }, nil
end
vim.o.hidden = true
vim.fn.writefile({ "# Bars", "", "the document" }, _G.fixture .. "/doc.md")
vim.fn.writefile({ "# A" }, _G.fixture .. "/a.md")
vim.fn.writefile({ "# B" }, _G.fixture .. "/b.md")
vim.cmd.badd(vim.fn.fnameescape(_G.fixture .. "/a.md"))
vim.cmd.badd(vim.fn.fnameescape(_G.fixture .. "/b.md"))
-- Listed before the start and never shown: the group bar must list it as soon as it is on.
vim.fn.writefile({ "# D" }, _G.fixture .. "/d.md")
vim.cmd.badd(vim.fn.fnameescape(_G.fixture .. "/d.md"))
-- The listed buffer whose name ends in "/<tail>", or nil.
function _G.listed(tail)
  for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
    if vim.endswith(vim.fs.normalize(info.name), "/" .. tail) then
      return info.bufnr
    end
  end
end
function _G.current(tail)
  return vim.endswith(vim.fs.normalize(vim.api.nvim_buf_get_name(0)), "/" .. tail)
end
assert(_G.open_doc())]]

-- The item of the buffer named `n` in bar `bar`, then a part of it.
local function item(bar, n)
  return ("[...document.querySelectorAll('#%s .mdview-bufitem')]"):format(bar)
    .. (".find(i => i.querySelector('button').textContent.trim().startsWith('%s'))"):format(n)
end
local function click(js)
  return "(" .. js .. ".click(), true)"
end
local function entry(n)
  return item("mdview-bufferbar", n) .. ".querySelector('button:not(.mdview-tab-close)')"
end
local function closer(n)
  return item("mdview-bufferbar", n) .. ".querySelector('.mdview-tab-close')"
end
local function menu(action)
  return "(document.querySelector('.mdview-copy-button').click(), "
    .. ("document.querySelector('[data-action=\"%s\"]').click(), true)"):format(action)
end
local HEADING = "document.querySelector('#mdview-root h1')?.textContent.includes('Bars')"

return {
  id = "mdview.bars-page",
  title = "mdview: buffer and group bars switch, mark and close buffers; the Copy menu opens a new buffer or tab",
  task = "mdview.nvim/buffer-und-gruppenleiste-buffer-schliessen-und-neuer-buffer",
  engine = "multi",
  targets = {
    editor = { engine = "rpc", size = { rows = 30, cols = 120 } },
    page = { engine = "browser", size = { rows = 700, cols = 1000 } },
    -- a second preview of the same session: the order of a move shows there too
    other = { engine = "browser", size = { rows = 500, cols = 800 } },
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
  steps = {
    { on = "editor", lua = SETUP, timeout = 30000, note = "mdview with doc.md, a.md and b.md" },
    { on = "editor", keys = ":MDView start<CR>" },
    { on = "editor", wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { on = "editor", wait = [[#_G.opened >= 1]], timeout = 30000, note = "the start opened the preview" },
    { on = "editor", lua = [[return _G.opened[1] ]], as = "link" },
    { on = "page", open = "${link}" },
    { on = "page", wait = HEADING, timeout = 15000 },
    { on = "editor", keys = ":MDView bufferbar on<CR>" },
    {
      on = "page",
      wait = item("mdview-bufferbar", "a.md") .. " && " .. item("mdview-bufferbar", "b.md"),
      timeout = 10000,
      note = "the buffer bar lists the buffers, each with a ×",
    },
    { on = "page", expect = "!!" .. closer("a.md") .. " && " .. closer("a.md") .. ".textContent === '×'" },
    { on = "page", expect = click(entry("a.md")), note = "click a.md" },
    { on = "editor", wait = [[_G.current("a.md")]], timeout = 5000, note = "Neovim shows a.md" },
    {
      on = "editor",
      lua = [[local b = _G.listed("b.md"); vim.fn.bufload(b)
vim.api.nvim_buf_set_lines(b, 0, -1, false, { "# B changed" })
return vim.bo[b].modified]],
      note = "b.md gets unsaved changes",
    },
    {
      on = "page",
      wait = "!!" .. item("mdview-bufferbar", "b.md") .. "?.querySelector('.mdview-tab-modified')",
      timeout = 5000,
      note = "b.md has the dot",
    },
    {
      on = "page",
      expect = item("mdview-bufferbar", "b.md") .. ".querySelector('.mdview-tab-modified').textContent === '●'",
    },
    { on = "page", expect = click(closer("a.md")), note = "× of a.md, the buffer in the current window" },
    {
      on = "editor",
      wait = [[_G.listed("a.md") == nil and _G.current("doc.md")]],
      timeout = 5000,
      note = "a.md is closed, the window shows the alternate buffer doc.md",
    },
    { on = "page", wait = "!" .. item("mdview-bufferbar", "a.md"), timeout = 5000, note = "and leaves the bar" },
    { on = "page", expect = click(closer("b.md")), note = "× of the modified b.md, once" },
    {
      on = "page",
      expect = closer("b.md") .. ".textContent === 'Discard?'",
      note = "it asks first",
    },
    { on = "editor", expect = [[_G.listed("b.md") ~= nil]], note = "b.md is still there" },
    { on = "page", expect = click(closer("b.md")), note = "the second click" },
    {
      on = "editor",
      wait = [[_G.listed("b.md") == nil]],
      timeout = 5000,
      note = "b.md is closed, its changes discarded",
    },
    { on = "editor", expect = [[vim.fn.readfile(_G.fixture .. "/b.md")[1] == "# B"]], note = "the file is unchanged" },
    { on = "editor", keys = ":MDView groupbar on<CR>" },
    {
      on = "page",
      wait = "!!" .. item("mdview-groupbar", "doc.md") .. "?.querySelector('.mdview-tab-close')",
      timeout = 10000,
      note = "the group bar has the × too",
    },
    {
      on = "page",
      wait = "!!" .. item("mdview-groupbar", "d.md"),
      timeout = 5000,
      note = "d.md, listed before :MDView start and never shown, is in the group bar without entering it",
    },
    {
      on = "editor",
      lua = [[vim.fn.writefile({ "# C" }, _G.fixture .. "/c.md")
vim.cmd.badd(vim.fn.fnameescape(_G.fixture .. "/c.md"))
return _G.listed("c.md") ~= nil and _G.current("doc.md")]],
      note = "c.md is added to the buffer list, never shown",
    },
    {
      on = "page",
      wait = "!!" .. item("mdview-groupbar", "c.md"),
      timeout = 5000,
      note = "the group bar lists it at once, without entering it",
    },
    {
      on = "editor",
      lua = [[local names = {}
for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do -- by buffer number, as :ls
  local tail = vim.fn.fnamemodify(info.name, ":t")
  if tail:match("%.md$") then
    names[#names + 1] = tail
  end
end
return table.concat(names, ",")]],
      as = "order",
      note = "the order of :ls",
    },
    {
      on = "page",
      expect = "[...document.querySelectorAll('#mdview-groupbar .mdview-bufitem button:not(.mdview-tab-close)')]"
        .. ".map(b => b.textContent.trim()).filter(t => /\\.md/.test(t)).map(t => t.replace(/\\.md.*/, '.md'))"
        .. ".join() === '${order}'",
      note = "the group bar in the order of :ls (buffer number), not by when a buffer was first shown",
    },
    {
      on = "editor",
      lua = [[for i = 1, 10 do
  local f = _G.fixture .. ("/many-%02d.md"):format(i)
  vim.fn.writefile({ "# Many " .. i }, f)
  vim.cmd.badd(vim.fn.fnameescape(f))
end
return #vim.fn.getbufinfo({ buflisted = 1 })]],
      note = "ten more buffers: the lists of both bars are now several KiB, over the relay's old 1 KiB cap",
    },
    {
      on = "page",
      wait = "!!" .. item("mdview-groupbar", "many-10.md") .. " && !!" .. item("mdview-bufferbar", "many-10.md"),
      timeout = 5000,
      note = "both bars list the last one: the control message arrived whole",
    },
    { on = "editor", lua = [[_G.before = #_G.opened; return _G.before]] },
    { on = "editor", keys = ":MDView open<CR>", note = ":MDView open: a second tab on the session" },
    { on = "editor", wait = [[#_G.opened > _G.before]], timeout = 5000 },
    { on = "editor", lua = [[return _G.opened[#_G.opened] ]], as = "second" },
    { on = "other", open = "${second}" },
    {
      on = "other",
      wait = "!!" .. item("mdview-bufferbar", "many-10.md"),
      timeout = 15000,
      note = "a second preview shows the buffer bar too",
    },
    -- Moving a buffer: Alt+ArrowLeft on a buffer, then a drag with the pointer
    {
      on = "page",
      expect = "(() => { window.__flips = []; const real = Element.prototype.animate;"
        .. " Element.prototype.animate = function (frames, opts) {"
        .. " if (this.matches('.mdview-bufitem')) window.__flips.push(this.dataset.buf);"
        .. " return real.call(this, frames, opts); }; return true; })()",
      note = "record the glide animations of the buffers",
    },
    {
      on = "page",
      expect = "("
        .. item("mdview-bufferbar", "many-10.md")
        .. ".querySelector('button').focus(), "
        .. "document.activeElement.dispatchEvent(new KeyboardEvent('keydown',"
        .. " { key: 'ArrowLeft', altKey: true, bubbles: true, cancelable: true })), true)",
      note = "Alt+ArrowLeft on many-10.md",
    },
    {
      on = "editor",
      wait = [[(function()
  local pos = {}
  for i, e in ipairs(require("mdview.core.tab_bar").buffer_list()) do
    pos[e.id] = i
  end
  return pos[_G.listed("many-10.md")] + 1 == pos[_G.listed("many-09.md")]
end)()]],
      timeout = 5000,
      note = "Neovim's order has many-10.md right before many-09.md",
    },
    {
      on = "page",
      wait = "(() => { const names = bar => [...document.querySelectorAll('#' + bar + ' .mdview-bufitem')]"
        .. ".map(i => i.querySelector('.mdview-tab-name').textContent);"
        .. " return ['mdview-bufferbar', 'mdview-groupbar'].every(bar => {"
        .. " const n = names(bar); return n.indexOf('many-10.md') + 1 === n.indexOf('many-09.md'); }); })()",
      timeout = 5000,
      note = "both bars show it there",
    },
    {
      on = "page",
      expect = "window.__flips.length >= 2",
      note = "and the buffers glided there (FLIP), not jumped",
    },
    {
      on = "page",
      -- A drag measures where the buffers stand on screen: mid-glide, the one that moved still stands at its old place.
      wait = "['#mdview-bufferbar', '#mdview-groupbar'].every(bar =>"
        .. " (document.querySelector(bar)?.getAnimations({ subtree: true }).length ?? 0) === 0)",
      timeout = 5000,
      note = "the glide is over",
    },
    {
      on = "page",
      expect = "(() => { const bar = document.querySelector('#mdview-bufferbar');"
        .. " const b = "
        .. item("mdview-bufferbar", "many-01.md")
        .. ".querySelector('button');"
        .. " const items = [...bar.querySelectorAll('.mdview-bufitem')];"
        .. " const r = b.getBoundingClientRect(), last = items.at(-1).getBoundingClientRect();"
        .. " const at = x => ({ bubbles: true, cancelable: true, pointerId: 1, isPrimary: true,"
        .. " pointerType: 'mouse', button: 0, clientX: x, clientY: r.top + r.height / 2 });"
        .. " const x0 = r.left + r.width / 2;"
        .. " b.dispatchEvent(new PointerEvent('pointerdown', at(x0)));"
        .. " b.dispatchEvent(new PointerEvent('pointermove', at(x0 + 20)));"
        .. " b.dispatchEvent(new PointerEvent('pointermove', at(last.right + 5)));"
        .. " const marked = items.at(-1).dataset.drop === 'after';"
        .. " b.dispatchEvent(new PointerEvent('pointerup', at(last.right + 5)));"
        .. " b.click(); return marked; })()",
      note = "drag many-01.md past the last buffer: the last one is marked, the click after it is no pick",
    },
    {
      on = "editor",
      wait = [[(function()
  local list = require("mdview.core.tab_bar").buffer_list()
  return list[#list].id == _G.listed("many-01.md")
end)()]],
      timeout = 5000,
      note = "many-01.md is last in Neovim's order",
    },
    {
      on = "other",
      wait = "[...document.querySelectorAll('#mdview-bufferbar .mdview-bufitem')].at(-1)"
        .. "?.querySelector('.mdview-tab-name').textContent === 'many-01.md'",
      timeout = 5000,
      note = "the second preview shows the new order",
    },
    {
      on = "editor",
      expect = [[not _G.current("many-01.md")]],
      note = "and the drag did not switch to it",
    },
    -- The bar scrolls along at its edge; a touch drags after a long press
    {
      on = "page",
      expect = "(() => { const bar = document.querySelector('#mdview-bufferbar');"
        .. " bar.style.maxWidth = '320px'; bar.scrollLeft = bar.scrollWidth;"
        .. " window.__scrolled = bar.scrollLeft;"
        .. " const b = [...bar.querySelectorAll('.mdview-bufitem')].at(-1).querySelector('button');"
        .. " const r = b.getBoundingClientRect(), box = bar.getBoundingClientRect();"
        .. " const at = x => ({ bubbles: true, cancelable: true, pointerId: 1, isPrimary: true,"
        .. " pointerType: 'mouse', button: 0, clientX: x, clientY: r.top + r.height / 2 });"
        .. " b.dispatchEvent(new PointerEvent('pointerdown', at(r.left + 10)));"
        .. " b.dispatchEvent(new PointerEvent('pointermove', at(r.left - 20)));"
        .. " b.dispatchEvent(new PointerEvent('pointermove', at(box.left + 2)));"
        .. " return window.__scrolled > 0; })()",
      note = "a bar narrowed to 320 px, scrolled to its end: drag its last buffer to the left edge and hold",
    },
    {
      on = "page",
      wait = "document.querySelector('#mdview-bufferbar').scrollLeft < window.__scrolled - 50",
      timeout = 5000,
      note = "the bar scrolls back under the resting pointer",
    },
    {
      on = "page",
      expect = "(() => { document.body.dispatchEvent(new KeyboardEvent('keydown',"
        .. " { key: 'Escape', bubbles: true, cancelable: true }));"
        .. " const bar = document.querySelector('#mdview-bufferbar');"
        .. " const b = bar.querySelector('.mdview-bufitem-dragging, .mdview-bufitem');"
        .. " b.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, pointerId: 1, isPrimary: true }));"
        .. " b.click();"
        .. " bar.style.maxWidth = ''; return !bar.querySelector('[data-drop], .mdview-bufitem-dragging'); })()",
      note = "Escape ends it without a move (the click of the release is no pick)",
    },
    {
      on = "page",
      expect = "(() => { const b = "
        .. item("mdview-bufferbar", "many-05.md")
        .. ".querySelector('button'); const r = b.getBoundingClientRect();"
        .. " b.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, cancelable: true, pointerId: 7,"
        .. " isPrimary: true, pointerType: 'touch', button: 0, clientX: r.left + 10, clientY: r.top + 5 }));"
        .. " return !b.parentElement.classList.contains('mdview-bufitem-dragging'); })()",
      note = "a touch on many-05.md: no drag yet",
    },
    {
      on = "page",
      wait = item("mdview-bufferbar", "many-05.md") .. ".classList.contains('mdview-bufitem-dragging')",
      timeout = 3000,
      note = "held still, it drags after the long press",
    },
    {
      on = "page",
      expect = "(() => { const menu = new MouseEvent('contextmenu', { bubbles: true, cancelable: true });"
        .. " const b = "
        .. item("mdview-bufferbar", "many-05.md")
        .. ".querySelector('button'); b.dispatchEvent(menu);"
        .. " document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));"
        .. " b.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, pointerId: 7, isPrimary: true, pointerType: 'touch' }));"
        .. " b.click();"
        .. " return menu.defaultPrevented && !document.querySelector('.mdview-bufitem-dragging'); })()",
      note = "the long-press menu is held back; Escape lets go without a move",
    },
    {
      on = "editor",
      expect = [[(function()
  local list = require("mdview.core.tab_bar").buffer_list()
  return list[#list].id == _G.listed("many-01.md")
end)()]],
      note = "neither the edge drag nor the touch moved a buffer",
    },
    { on = "page", wait = "!!document.querySelector('.mdview-copy-button')", timeout = 5000 },
    { on = "page", expect = menu("new-buffer"), note = "Copy menu: Open in a new Neovim buffer" },
    {
      on = "editor",
      wait = [[_G.current("doc-copy.md")]],
      timeout = 5000,
      note = "the new buffer is in the current window",
    },
    {
      on = "page",
      -- Before the next Copy-menu request: one from the old document is refused ("the document on screen changed").
      wait = [[/[\\/]doc-copy\.md$/.test(history.state?.mdviewDoc ?? '')]],
      timeout = 5000,
      note = "and the preview shows it",
    },
    { on = "editor", expect = [[#vim.api.nvim_list_tabpages() == 1]], note = "no new tab" },
    { on = "editor", expect = [[vim.api.nvim_buf_get_lines(0, 0, -1, false)[1] == "# Bars"]] },
    { on = "page", expect = menu("new-tab"), note = "Copy menu: Open in a new Neovim tab" },
    {
      on = "editor",
      wait = [[#vim.api.nvim_list_tabpages() == 2]],
      timeout = 5000,
      note = "a tab of its own",
    },
    {
      on = "editor",
      expect = [[vim.api.nvim_buf_get_name(0):find("%-copy") ~= nil and vim.bo.modified]],
      note = "with a new, unsaved copy",
    },
    -- "Open…": a file of Neovim's cwd, picked in the page
    {
      on = "editor",
      lua = [[vim.fn.mkdir(_G.fixture .. "/pick", "p")
vim.fn.writefile({ "# Picked" }, _G.fixture .. "/pick/target.md")
vim.cmd.lcd(vim.fn.fnameescape(_G.fixture))
return vim.fn.getcwd()]],
      note = "the window's cwd is the fixture folder, which has pick/target.md",
    },
    {
      on = "page",
      wait = "!!document.querySelector('#mdview-bufferbar .mdview-tab-open')",
      timeout = 5000,
    },
    {
      on = "page",
      expect = click("document.querySelector('#mdview-bufferbar .mdview-tab-open')"),
      note = "Open… in the buffer bar",
    },
    {
      on = "page",
      wait = "document.querySelector('#mdview-filepicker')?.open === true"
        .. " && !!document.querySelector('#mdview-filepicker button[data-path=\"pick/target.md\"]')",
      timeout = 5000,
      note = "a modal dialog with the files of the cwd",
    },
    {
      on = "page",
      expect = "(() => { const s = document.querySelector('#mdview-filepicker input[type=search]');"
        .. " s.value = 'targ'; s.dispatchEvent(new Event('input'));"
        .. " return [...document.querySelectorAll('#mdview-filepicker button.mdview-filepicker-file')]"
        .. ".map(b => b.dataset.path).join() === 'pick/target.md'; })()",
      note = "the search narrows it to pick/target.md",
    },
    {
      on = "page",
      expect = click("document.querySelector('#mdview-filepicker button[data-path=\"pick/target.md\"]')"),
      note = "pick it",
    },
    {
      on = "editor",
      wait = [[_G.current("target.md")]],
      timeout = 5000,
      note = "Neovim opened it in the current window",
    },
    {
      on = "page",
      expect = "document.querySelector('#mdview-filepicker').open === false",
      note = "and the dialog is closed",
    },
  },
}
