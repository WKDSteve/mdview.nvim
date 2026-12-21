---@module 'tests.nvim.image_buffer_spec'
-- A buffer on a picture file (svg, png, ...) shows the picture in the preview:
-- what goes to the tab is a marker and the document's path, never the file's
-- bytes or text, and going back to Markdown brings the text back.

---@diagnostic disable: undefined-global, duplicate-set-field

local ws = require("mdview.adapter.ws_client")
local state = require("mdview.core.state")
local live = require("mdview.bindings.autocmds.live_push")
local buffer_switch = require("mdview.bindings.autocmds.buffer_switch")
local hub = require("mdview.bindings.autocmds.enter_hub")
local image_file = require("mdview.helper.image_file")
local previewable = require("mdview.helper.previewable")
local mirror = require("mdview.core.mirror")
local normalize = require("mdview.helper.normalize")
local ui_reset = require("TESTS.nvim.helpers.ui_reset")

local ROOM = "spec/preview/room.md"

local dir = vim.fn.tempname()

local function write(name, text)
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/" .. name
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
  return path
end

--- Open without FileType: the xml ftplugin of an .svg defines user commands that
--- would stay behind.
local function open(path)
  vim.cmd("noautocmd edit " .. vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  if path:match("%.md$") then
    vim.cmd("noautocmd setlocal filetype=markdown")
  end
  vim.api.nvim_exec_autocmds("BufEnter", { buffer = buf })
  return buf
end

describe("picture buffers", function()
  local orig_content, orig_doc, orig_ready, orig_server
  local sent, docs, orig_version
  local server_args = require("mdview.adapter.server_args")
  local config = require("mdview.config")
  local orig_sources = server_args.sources

  before_each(function()
    ui_reset.snapshot()
    sent, docs = {}, {}
    -- A release that has the feature, whatever this checkout has built.
    orig_version = config.defaults.install.version
    config.defaults.install.version = "v0.4.18"
    orig_content, orig_doc, orig_ready = ws.send_content, ws.send_doc, ws.wait_ready
    orig_server = state.get_server
    ws.send_content = function(key, lines)
      sent[#sent + 1] = { key = key, text = table.concat(lines, "\n") }
    end
    ws.send_doc = function(key, path)
      docs[#docs + 1] = { key = key, path = path }
    end
    ws.wait_ready = function(cb)
      cb(true)
    end
    state.get_server = function()
      return {}
    end
    state.set_preview_key(ROOM)
    live._last_doc = {}
    hub.reset()
    buffer_switch.attach()
  end)

  after_each(function()
    hub.reset()
    ws.send_content, ws.send_doc, ws.wait_ready = orig_content, orig_doc, orig_ready
    state.get_server = orig_server
    state.set_preview_key(nil)
    config.defaults.install.version = orig_version
    server_args.sources = orig_sources
    ui_reset.restore()
    -- Neovim's matchparen arms this on the buffers the cases enter; it is no state of theirs.
    pcall(vim.api.nvim_clear_autocmds, { group = "matchparen", event = "SafeState" })
  end)

  it("are previewable with any_file off, but not mirrored line for line", function()
    for _, name in ipairs({ "a.svg", "b.png", "c.JPG", "d.gif", "e.webp" }) do
      local buf = open(write(name, "<svg/>"))
      assert.is_true(previewable.is(buf), name)
      assert.is_true(previewable.is_image(buf), name)
      assert.is_false(previewable.mirrors_source(buf), name)
    end
    assert.is_false(image_file.is_file(dir .. "/missing.png"))
  end)

  it("push a marker, never the file, and follow a change of the file", function()
    local path = write("secret.svg", "<svg><!-- SECRET --></svg>")
    local buf = open(path)
    local first = table.concat(mirror.lines(buf), "\n")
    assert.truthy(first:match("^mdview%-image:[%d%-]+$"))
    assert.are.equal(first, table.concat(mirror.lines_for_path(path), "\n"))
    write("secret.svg", "<svg><!-- SECRET, longer --></svg>")
    assert.are_not.equal(first, table.concat(mirror.lines(buf), "\n"))
  end)

  it("switch the tab to the picture and back to the text", function()
    local md = write("doc.md", "# text")
    local svg = write("diagram.svg", "<svg/>")
    open(md)
    sent, docs = {}, {}
    open(svg)
    assert.are.equal(ROOM, sent[#sent].key)
    assert.truthy(sent[#sent].text:match("^mdview%-image:"))
    assert.are.equal(normalize.path(vim.api.nvim_buf_get_name(0)), docs[#docs].path)
    assert.truthy(docs[#docs].path:match("diagram%.svg$"))

    open(md)
    assert.are.equal("# text", sent[#sent].text)
    assert.truthy(docs[#docs].path:match("doc%.md$"))
  end)

  it("name a picture the initial push seeds the room with, so the relay knows its folder", function()
    local path = write("start.png", "bytes")
    require("mdview.bindings.usrcmds.start.server.try_push").try_push(path, mirror.lines_for_path(path))
    assert.is_true(vim.wait(2000, function()
      return #docs > 0
    end))
    assert.are.equal(path, docs[1].path)
  end)

  it("are left alone while the client bundle in use is too old for them", function()
    local path = write("old.png", "bytes")
    local buf = open(path)
    server_args.sources = function()
      return { binary = { path = "b", source = "release" }, web_root = { path = "w", source = "release" } }
    end
    config.defaults.install.version = "v0.4.17"
    assert.is_false(previewable.is(buf))
    assert.are.same({ "bytes" }, mirror.lines(buf))
    config.defaults.install.version = "v0.4.18"
    assert.is_true(previewable.is(buf))
  end)

  it("are left alone on a shared relay of a release that cannot show them", function()
    local shared = require("mdview.adapter.shared_relay")
    local path = write("shared.png", "bytes")
    local buf = open(path)
    local attached, pictures = shared._attached, shared._pictures
    shared._attached, shared._pictures = true, false
    local old = previewable.is(buf)
    shared._pictures = true
    local new = previewable.is(buf)
    shared._attached, shared._pictures = attached, pictures
    assert.is_false(old)
    assert.is_true(new)
  end)

  it("widen ft_pattern for the autocmds, unless it matches everything", function()
    assert.are.same({ "*" }, image_file.with_patterns({ "*" }))
    local patterns = image_file.with_patterns({ "*.md" })
    assert.are.equal("*.md", patterns[1])
    assert.truthy(vim.tbl_contains(patterns, "*.[sS][vV][gG]"))
  end)
end)
