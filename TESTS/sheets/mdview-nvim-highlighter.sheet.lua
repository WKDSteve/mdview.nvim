-- `browser.highlighter = "nvim"` with the real relay and color_my_ascii (plugin roadmap testplan L4 Z.289/295 and
-- QW1 Z.307; task ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke). Setup and helpers: TESTS/sheets/_relay.lua.
-- * L4 Z.289: a document with a lua and a yaml block: the spans pushed to the relay paint the lua block only (the
--   yaml one is left to highlight.js in the tab)
-- * L4 Z.295: after `:colorscheme` and an edit the next push carries other colours
-- * QW1 Z.307: with `any_file` a Lua file is previewed: its text goes to the relay under its own .lua path (the tab
--   shows it as one code block, `TESTS/client/fileKind.test.ts`)
-- How the sheet reads what was pushed: the relay takes spans by POST and hands them to the tabs over the websocket,
-- it has no GET for them. So the sheet records the payload where mdview hands it to the transport
-- (`ws_client.send_spans`, `ws_client.send_markdown`) and passes every call on to the real relay. The colours in a
-- browser stay with a person (`judge`).
-- below .deps/ in CI, else beside the checkout
local CMA =
  [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)('color_my_ascii.nvim')]]

return {
  id = "mdview.nvim-highlighter",
  title = "mdview: highlighter = nvim pushes the colours of the lua block, again after :colorscheme; any_file",
  task = "ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_binary() ~= nil]],
      reason = "the relay of this checkout is not built (node scripts/build-go.mjs)",
    },
    {
      lua = "vim.uv.fs_stat(" .. CMA .. " .. '/lua/color_my_ascii/init.lua') ~= nil",
      reason = "no checkout of color_my_ascii.nvim beside this one",
    },
  },
  steps = {
    {
      lua = "local cma = vim.fs.normalize(" .. CMA .. [[)
      vim.opt.rtp:append(cma)
      package.path = cma .. "/lua/?.lua;" .. cma .. "/lua/?/init.lua;" .. package.path
      dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").setup({
        browser = { highlighter = "nvim" },
        experimental = { any_file = true },
      })
      require("color_my_ascii").setup({})
      local ws = require("mdview.adapter.ws_client")
      _G.spans, _G.pushed = {}, {}
      local send_spans, send_markdown = ws.send_spans, ws.send_markdown
      ws.send_spans = function(key, json)
        _G.spans[#_G.spans + 1] = { key = key, payload = json and vim.json.decode(json) or false }
        return send_spans(key, json)
      end
      ws.send_markdown = function(path, markdown, opts)
        _G.pushed[#_G.pushed + 1] = { path = vim.fs.normalize(path), text = markdown }
        return send_markdown(path, markdown, opts)
      end
      -- the payload of the last push that painted something
      _G.last = function()
        for i = #_G.spans, 1, -1 do
          if _G.spans[i].payload then return _G.spans[i].payload end
        end
      end
      -- the foreground of the first span of the lua block
      _G.fg = function()
        local p = _G.last()
        local rows = p and p.blocks[1] and p.blocks[1].rows
        local s = rows and rows[1] and rows[1][1]
        return s and s.f
      end
      vim.fn.writefile({ "# Code", "", "```lua", "local answer = 42", "return answer", "```", "",
        "```yaml", "key: value", "```" }, _G.fixture .. "/code.md")
      vim.fn.writefile({ "local M = {}", "return M" }, _G.fixture .. "/plain.lua")]],
      note = "mdview with highlighter = nvim and any_file, color_my_ascii, the pushes recorded; a document with lua and yaml",
    },
    { keys = ":edit " .. "<C-r>=g:mdview_sheet_fixture<CR>/code.md<CR>", note = "open the document" },
    { keys = ":MDView start<CR>", note = "start the preview" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },

    -- L4 Z.289
    {
      wait = [[_G.last() ~= nil]],
      timeout = 15000,
      note = "L4: spans were pushed",
    },
    {
      expect = [[#_G.last().blocks == 1 and _G.last().blocks[1].line == 4]],
      note = "L4: one painted block, the lua one (its first line is line 4); the yaml block has none",
    },
    { lua = [[_G.fg1 = _G.fg(); _G.n1 = #_G.spans]] },
    { expect = [[_G.fg1 ~= nil]], note = "L4: the first span of the lua block has a colour" },

    -- L4 Z.295
    { keys = ":colorscheme blue<CR>", note = "another colour scheme" },
    { keys = "Go<Esc>", note = "and an edit below the blocks" },
    {
      wait = [[#_G.spans > _G.n1 and _G.fg() ~= nil and _G.fg() ~= _G.fg1]],
      timeout = 15000,
      note = "L4: the next push carries the colours of the new scheme",
    },

    -- QW1
    { keys = ":edit " .. "<C-r>=g:mdview_sheet_fixture<CR>/plain.lua<CR>", note = "open a Lua file" },
    { keys = ":MDView start<CR>", note = "preview it" },
    {
      wait = [[(function() for _, p in ipairs(_G.pushed) do
        if p.path == _G.fixture .. "/plain.lua" and p.text:find("local M = {}", 1, true) then return true end
      end return false end)()]],
      timeout = 15000,
      note = "QW1: with any_file the Lua file goes to the relay under its .lua path",
    },
  },
  judge = {
    "In the browser the lua block has the colours of the buffer and the yaml block those of highlight.js (L4 Z.291)",
  },
}
