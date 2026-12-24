-- What a preview tab sends to Neovim, for the opt-in features: a clicked link
-- (`experimental.click_navigate`), a scroll in the page (`experimental.reverse_scroll`), a click that sets the cursor
-- (`browser.click_sets_cursor`) and a saved block (`edit_blocks`). The requests are the ones the client makes
-- (src/client: clickNav, scrollSync, writeBack), sent with curl (`_G.page`); what Neovim sends back is read by the tab
-- stand-in. With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- That the client sends these on a click or a scroll: TESTS/client/{clickNav,scrollSync,clickCursor,blockEdit}*.test.ts.
-- Left by hand: whether the lag of reverse scroll feels right (`transport.inbound_poll_ms`).
return {
  id = "mdview.from-page",
  title = "mdview: a clicked link, a scroll, a click and a saved block from the page reach the editor",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_kind() ~= nil]],
      reason = "neither the relay of this checkout nor node for its stand-in",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
  },
  steps = {
    {
      lua = [[_G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      local long = {}
      for i = 1, 101 do long[i] = "line " .. i end
      _G.relay.setup({
        either = true,
        experimental = { click_navigate = true, reverse_scroll = true },
        browser = { click_sets_cursor = true },
        config = { edit_blocks = true },
        files = {
          ["sub/other.md"] = { "# Other", "", "[back](../doc.md)", "", "other text" },
          ["sub/my notes.md"] = { "# Notes", "", "notes text" },
          ["long.md"] = long,
        },
      })
      _G.name = function() return vim.fs.normalize(vim.api.nvim_buf_get_name(0)) end
      _G.row = function() return vim.api.nvim_win_get_cursor(0)[1] end]],
      timeout = 30000,
      note = "mdview with the opt-in features on",
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { wait = [[#_G.browser() == 1]], timeout = 15000, note = "one tab" },
    {
      expect = [[(function()
        local url = table.concat(_G.browser()[1].argv, " ")
        return url:find("&nav=1", 1, true) and url:find("&rscroll=1", 1, true) and url:find("&clickcursor=1", 1, true)
          and url:find("&edit=1", 1, true) and true or false
      end)()]],
      note = "its URL switches the four features on in the client",
    },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000 },

    -- click_navigate
    { lua = [[_G.page("nav", "sub/other.md")]], note = "click [x](sub/other.md)" },
    { wait = [[_G.name() == _G.at("sub/other.md")]], timeout = 5000, note = "Neovim opens it" },
    {
      wait = [[_G.t.shows("other text") and _G.t.doc() == _G.at("sub/other.md")]],
      timeout = 5000,
      note = "and the tab follows",
    },
    { lua = [[_G.page("nav", "my%20notes.md")]], note = "a link beside that document, a space in its name" },
    { wait = [[_G.name() == _G.at("sub/my notes.md") and _G.t.shows("notes text")]], timeout = 5000 },
    { lua = [[_G.page("nav", "../doc.md")]], note = "and up again" },
    { wait = [[_G.name() == _G.at("doc.md") and _G.t.shows("text")]], timeout = 5000 },
    { lua = [[_G.page("nav", "gone.md")]], note = "a link to a file that is not there" },
    { wait = [[_G.heard("click-navigate: file not found: ") and _G.heard("gone.md")]], timeout = 5000 },
    { expect = [[_G.name() == _G.at("doc.md") and vim.fn.bufnr("gone.md") == -1]], note = "opens nothing" },

    -- click_sets_cursor
    { keys = "gg" },
    { lua = [[_G.page("cursor", '{"line":4,"col":6}', "&doc=" .. _G.at("doc.md"))]], note = "click into line 4" },
    {
      wait = [[vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 4, 6 })]],
      timeout = 5000,
      note = "the cursor is there",
    },

    -- edit_blocks: the page sends the lines it shows and the new text
    {
      lua = [[_G.page("edit", vim.json.encode({ start = 8, ["end"] = 8, expected = "text", text = "text, edited" }),
        "&doc=" .. _G.at("doc.md"))]],
      note = "save an edited block",
    },
    { wait = [[_G.buf_has("text, edited")]], timeout = 5000, note = "the buffer has it" },
    { wait = [[_G.t.shows("text, edited")]], timeout = 5000, note = "and the tab shows it" },
    {
      lua = [[_G.page("edit", vim.json.encode({ start = 8, ["end"] = 8, expected = "text", text = "lost" }),
        "&doc=" .. _G.at("doc.md"))]],
      note = "save a block the page showed before that",
    },
    { wait = [[_G.heard("preview edit dropped: the lines changed in the buffer")]], timeout = 5000 },
    { expect = [[not _G.buf_has("lost")]], note = "a stale edit changes nothing" },
    {
      wait = [[(_G.t.last(5) or { text = "" }).text:find("Not saved", 1, true) ~= nil]],
      timeout = 5000,
      note = "the tab says so",
    },

    -- reverse_scroll
    { lua = [[vim.cmd("silent write"); _G.edit("long.md")]] },
    { wait = [[_G.t.shows("line 101")]], timeout = 5000 },
    { expect = [[_G.row() == 1]] },
    { lua = [[_G.pings = #_G.t.got; _G.page("scrollback", "0.5")]], note = "scroll the page to the middle" },
    { wait = [[_G.row() == 51]], timeout = 5000, note = "the cursor follows" },
    { expect = [[_G.holds(400, "_G.t.line() ~= 51")]], note = "and is not sent back to the page as a scroll" },
    { lua = [[_G.page("scrollback", "1")]], note = "to the end" },
    { wait = [[_G.row() == 101]], timeout = 5000 },
    { lua = [[_G.page("scrollback", "0")]], note = "and to the top" },
    { wait = [[_G.row() == 1]], timeout = 5000 },

    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000 },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000, note = "the relay is gone" },
  },
}
