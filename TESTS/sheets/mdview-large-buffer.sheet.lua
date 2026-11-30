-- A large unsaved buffer reaches a tab whole, and typing leaves no files in the temp folder (task
-- mdview.nvim/abnahme-post-body-ueber-stdin-grosser-puffer-und-idempotente, mdview.nvim@28eec6c: every POST body goes
-- through curl's stdin). The real relay of this checkout (TESTS/sheets/_relay.lua); the tab is the stand-in
-- TESTS/sheets/tab_standin.mjs, joined to the room of the document over /ws as the page does, so what a tab gets is
-- read as bytes. The document gets about 3 MB of text it never saved (far beyond a command line), ending in a marker; then three lines are typed.
return {
  id = "mdview.large-buffer",
  title = "mdview: a 3 MB unsaved buffer reaches the tab whole, and typing writes no temp files",
  task = "mdview.nvim/abnahme-post-body-ueber-stdin-grosser-puffer-und-idempotente",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser", "cursor", "edit" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_binary() ~= nil]],
      reason = "the relay of this checkout is not built (node scripts/build-go.mjs)",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").setup({ browser = { browser_autostart = false } })
      -- the tab stand-in: one JSON line per message of its room
      _G.tab = {}
      _G.join = function(key)
        local token = require("mdview.core.state").get_token() or ""
        local port = vim.g.mdview_server_port or _G.port
        _G.tab_job = vim.system(
          { "node", vim.fn.getcwd() .. "/TESTS/sheets/tab_standin.mjs", tostring(port), token, key },
          { text = true, stdout = function(_, data)
            for line in (data or ""):gmatch("[^\n]+") do
              local ok, msg = pcall(vim.json.decode, line)
              if ok then _G.tab[#_G.tab + 1] = msg end
            end
          end }
        )
      end
      _G.got = function(marker, min)
        for _, m in ipairs(_G.tab) do
          if m.kind == "content" and m.tail:find(marker, 1, true) and m.bytes >= (min or 0) then return true end
        end
        return false
      end
      -- what lies in the temp folders the child writes to
      _G.temps = function()
        local seen = {}
        for _, dir in ipairs({ vim.env.TEMP, vim.env.TMP, vim.env.TMPDIR, vim.fs.dirname(vim.fn.tempname()) }) do
          if dir and dir ~= "" and vim.uv.fs_stat(dir) then
            for name in vim.fs.dir(dir) do seen[dir .. "/" .. name] = true end
          end
        end
        return seen
      end]],
      note = "the real relay, no browser; the tab stand-in and the temp listing ready",
    },
    { expect = [[_G.open_doc()]], note = "the Markdown document is open" },
    { keys = ":MDView start<CR>", note = "start the preview" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    {
      lua = [[_G.join(require("mdview.core.state").get_preview_key() or require("mdview.helper.target_key").resolve(0))]],
      timeout = 30000,
      note = "a tab joins the room of the document",
    },
    { wait = [[#_G.tab > 0]], timeout = 10000, note = "the tab got the document" },
    {
      lua = [[local lines = {}
      local row = ("lorem ipsum dolor sit amet "):rep(4)
      for i = 1, 27000 do lines[i] = ("%06d %s"):format(i, row) end
      lines[#lines + 1] = "END-OF-THE-LARGE-BUFFER"
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
      _G.size = #table.concat(lines, "\n")
      assert(vim.bo.modified and _G.size > 3000000, "not an unsaved buffer above 3 MB")]],
      timeout = 30000,
      note = "about 3 MB of text in the buffer, not saved",
    },
    {
      wait = [[_G.got("END-OF-THE-LARGE-BUFFER", _G.size)]],
      timeout = 30000,
      note = "the tab got all of it, to its last line",
    },
    { lua = [[_G.before = _G.temps()]], timeout = 30000, note = "the temp folders now" },
    { keys = "Gotyped one<CR>typed two<CR>typed three<Esc>", note = "type three lines" },
    { wait = [[_G.got("typed three", _G.size)]], timeout = 30000, note = "the tab got the typed lines" },
    {
      -- a `lua` step with a limit of its own: the child may still be pushing the 3 MB of the last keystroke
      lua = [[for path in pairs(_G.temps()) do
        if not _G.before[path] then error("new in the temp folder: " .. path) end
      end]],
      timeout = 60000,
      note = "typing wrote nothing into a temp folder",
    },
    { lua = [[if _G.tab_job then _G.tab_job:kill(9) end]], timeout = 30000 },
    { keys = ":MDView stop<CR>", note = "stop the preview" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000, note = "the session is gone" },
  },
}
