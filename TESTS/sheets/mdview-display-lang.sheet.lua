-- The display language with the real language.nvim (task ALL/display-lang-live-check): the specs stand in for
-- language.nvim; here its `custom` engine runs a stand-in translator (TESTS/sheets/fake_translate.mjs, every line
-- gets `EN~`), the real relay of this checkout carries the text, and a tab stand-in (TESTS/sheets/tab_standin.mjs)
-- reads what a browser tab would get.
-- * the tab shows the translated document; the buffer stays as it is
-- * an edit is translated after the pause, and only the changed paragraph goes to the engine (the rest from the cache)
-- * an engine that fails (no network) leaves the original in the tab and says so once
-- * reuse mode: a switch to another document shows that document's translation, never the previous one's
-- * `:MDView lang off` shows the original at once; standalone mode refuses while a display language is set
-- Real engines (DeepL, Claude, Ollama), the feel of the latency and the look in a browser stay a hand run.
-- below .deps/ in CI, else beside the checkout
local LANGUAGE =
  [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)("language.nvim")]]

return {
  id = "mdview.display-lang",
  title = "mdview: display language through the real language.nvim, a stand-in engine and the real relay",
  task = "ALL/display-lang-live-check",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_binary() ~= nil]],
      reason = "the relay of this checkout is not built (node scripts/build-go.mjs)",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the stand-ins" },
    {
      lua = "vim.uv.fs_stat(" .. LANGUAGE .. ") ~= nil",
      reason = "no checkout of language.nvim in .deps/ or beside this one",
    },
  },
  steps = {
    {
      lua = [[vim.opt.rtp:prepend(]] .. LANGUAGE .. [[)
      _G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ browser = {
        browser_autostart = false, behavior = "reuse", display_lang = "en", display_lang_debounce_ms = 300,
      } })
      -- What the engine was asked, call by call; `_G.fail` makes it an engine without network.
      _G.asked, _G.fail = {}, false
      local fake = vim.fn.getcwd() .. "/TESTS/sheets/fake_translate.mjs"
      require("language").setup({ translate = {
        engine = "custom", fallback = {},
        custom = {
          cmd = function(lines)
            _G.asked[#_G.asked + 1] = table.concat(lines, "\n")
            return { "node", fake, _G.fail and "fail" or "ok", stdin = table.concat(lines, "\n") }
          end,
          parse = function(out) return vim.split((out:gsub("\r", "")), "\n", { plain = true }) end,
        },
      } })
      _G.got = {}
      -- The newest document the tab got (scroll pings and other control messages come between).
      _G.last = function()
        for i = #_G.got, 1, -1 do
          if _G.got[i].kind == "content" then return _G.got[i].tail end
        end
        return ""
      end
      _G.said = function(text)
        local n = 0
        for _, m in ipairs(_G.msgs) do if m.msg:find(text, 1, true) then n = n + 1 end end
        return n
      end
      _G.asked_for = function(from, text)
        for i = from + 1, #_G.asked do if _G.asked[i]:find(text, 1, true) then return true end end
        return false
      end]],
      timeout = 30000,
      note = "language.nvim with the stand-in engine, the real relay, display language en",
    },
    { expect = [[_G.open_doc()]], note = "the Markdown document is open" },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    { lua = [[assert(require("mdview").open())]], timeout = 30000 },
    {
      lua = [[_G.key = assert(require("mdview.core.state").get_preview_key())
      _G.tab = _G.relay.join_tab(_G.key, function(msg) _G.got[#_G.got + 1] = msg end)]],
      timeout = 30000,
      note = "a tab stand-in joins the room of doc.md",
    },
    { wait = [[_G.last():find("EN~text", 1, true) ~= nil]], timeout = 20000, note = "the tab shows the translation" },
    {
      expect = [[vim.api.nvim_buf_get_lines(0, -2, -1, false)[1] == "text" and #_G.asked >= 1]],
      note = "the buffer is unchanged; the engine was asked",
    },
    { shot = "translated" },

    -- an edit: translated after the pause, only the changed paragraph asked
    { lua = [[_G.before = #_G.asked; vim.api.nvim_buf_set_lines(0, -2, -1, false, { "text changed" })]] },
    {
      wait = [[_G.last():find("EN~text changed", 1, true) ~= nil]],
      timeout = 20000,
      note = "the edit arrives translated after the pause",
    },
    {
      expect = [[_G.asked_for(_G.before, "text changed") and not _G.asked_for(_G.before, "first task")]],
      note = "the engine got the changed paragraph, the others came from the cache",
    },

    -- an engine without network
    {
      lua = [[_G.fail = true; _G.before = #_G.msgs; vim.api.nvim_buf_set_lines(0, -2, -1, false, { "text offline" })]],
    },
    {
      wait = [[_G.last():find("text offline", 1, true) ~= nil and _G.last():find("EN~text offline", 1, true) == nil]],
      timeout = 20000,
      note = "the tab shows the original of the edit",
    },
    -- The message comes after the engine (a node process of its own) failed: under load later than the tab's
    -- original, so wait for it rather than a fixed time; then a window of its own for a second one.
    {
      wait = [[#_G.msgs - _G.before >= 1]],
      timeout = 20000,
      note = "the failure is said",
    },
    { lua = [[vim.wait(1500)]], timeout = 5000, note = "time for a second message, if one came" },
    {
      lua = [[local new = {}
      for i = _G.before + 1, #_G.msgs do new[#new + 1] = _G.msgs[i].msg end
      assert(#new == 1, "said " .. #new .. " times: " .. vim.inspect(new))]],
      note = "said once (the messages are named when not)",
    },
    { lua = [[_G.fail = false]] },

    -- reuse mode: another document in the same tab
    {
      lua = [[vim.fn.writefile({ "# Gamma", "", "other words" }, _G.fixture .. "/other.md")
      vim.cmd.edit(_G.fixture .. "/other.md")]],
      note = "switch to another document",
    },
    {
      wait = [[_G.last():find("EN~other words", 1, true) ~= nil]],
      timeout = 20000,
      note = "the tab shows the other document, translated",
    },
    {
      expect = [[(function() for i = #_G.got, 1, -1 do local t = _G.got[i].kind == "content" and _G.got[i].tail or ""
        if t:find("other words", 1, true) then return true end
        if t:find("text", 1, true) then return false end end return false end)()]],
      note = "after the switch nothing of doc.md came into the tab",
    },

    -- off, and standalone
    { keys = ":MDView lang off<CR>" },
    {
      wait = [[_G.last():find("other words", 1, true) ~= nil and _G.last():find("EN~", 1, true) == nil]],
      timeout = 10000,
      note = "off shows the original at once",
    },
    { lua = [[require("mdview.config").defaults.browser.display_lang = "en"; _G.before = #_G.msgs]] },
    { lua = [[require("mdview.bindings.usrcmds.standalone").run(nil, true)]] },
    {
      expect = [[_G.said("does not support") >= 1 and _G.said("lang off") >= 1]],
      note = "standalone refuses with a clear message while a display language is set",
    },
    { lua = [[_G.tab:kill(9)]] },
  },
}
