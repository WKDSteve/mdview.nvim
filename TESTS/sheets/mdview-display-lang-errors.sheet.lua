-- The error cases of the display language with the real language.nvim (task ALL/display-lang-live-check, the box
-- "Fehlerfälle"; mdview-display-lang covers the engine without network). Each case switches the engine with
-- `browser.display_lang_engine` and `:MDView lang en`, the real relay carries the text, and a tab stand-in
-- (TESTS/sheets/tab_standin.mjs) reads what a browser tab would get. In every case the tab keeps the original and the
-- editor says so once:
-- * DeepL without a key (no `translate.deepl.api_key`, no $DEEPL_API_KEY)
-- * the `ai` engine with a provider outside ai.nvim's allow-list (a stand-in ai.nvim; nothing is sent to it)
-- * the `ai` engine without ai.nvim: no silent fallback to another engine
-- * an engine that breaks off mid-run (TESTS/sheets/fake_translate.mjs abort: half an answer, exit 1)
-- * a run in flight cancelled by `:MDView lang off`: the original at once, the engine process ended, no late
--   translation and no error
-- below .deps/ in CI, else beside the checkout
local LANGUAGE =
  [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)("language.nvim")]]

return {
  id = "mdview.display-lang-errors",
  title = "mdview: display language error cases (no key, provider outside the policy, abort, cancel) keep the original",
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
      lua = [[vim.opt.rtp:prepend(]]
        .. LANGUAGE
        .. [[)
      vim.env.DEEPL_API_KEY = nil
      _G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ browser = {
        browser_autostart = false, behavior = "reuse", display_lang = "en", display_lang_debounce_ms = 300,
        display_lang_engine = "deepl",
      } })
      -- A stand-in ai.nvim: its policy lists only ollama; `ask` records every call (none may come).
      _G.ai_calls = 0
      package.loaded["ai"] = {
        ask = function() _G.ai_calls = _G.ai_calls + 1 end,
        config = function() return { provider = "claude" } end,
        policy = function() return { allowed = { "ollama" } } end,
      }
      package.loaded["ai.bulk"] = { run = function() _G.ai_calls = _G.ai_calls + 1 end }
      -- The custom engine: `_G.mode` picks the stand-in's behavior, `_G.pidfile` is where `slow` writes its pid.
      _G.asked, _G.mode = {}, "ok"
      _G.pidfile = vim.fn.tempname()
      local fake = vim.fn.getcwd() .. "/TESTS/sheets/fake_translate.mjs"
      require("language").setup({ translate = {
        engine = "custom", fallback = {},
        -- far beyond the cancel case's wait: only the cancel may end the slow run, not language.nvim's own timeout
        timeout_ms = 60000,
        deepl = { api_key = nil },
        ai = { provider = "claude" },
        custom = {
          cmd = function(lines)
            _G.asked[#_G.asked + 1] = table.concat(lines, "\n")
            return { "node", fake, _G.mode, _G.pidfile, stdin = table.concat(lines, "\n") }
          end,
          parse = function(out) return vim.split((out:gsub("\r", "")), "\n", { plain = true }) end,
        },
      } })
      _G.got = {}
      -- The documents the tab got after message number `from` (scroll pings and other control messages left out).
      _G.contents = function(from)
        local out = {}
        for i = (from or 0) + 1, #_G.got do
          if _G.got[i].kind == "content" then out[#out + 1] = _G.got[i].tail end
        end
        return out
      end
      -- The tab got a document after `from`, the newest one is the original, and none of them was translated.
      _G.original_since = function(from)
        local c = _G.contents(from)
        if #c == 0 or not c[#c]:find("text", 1, true) then return false end
        for _, t in ipairs(c) do if t:find("EN~", 1, true) then return false end end
        return true
      end
      _G.said = function(text, from)
        local n = 0
        for i = (from or 0) + 1, #_G.msgs do if _G.msgs[i].msg:find(text, 1, true) then n = n + 1 end end
        return n
      end
      -- Switch the engine and translate the current document again.
      _G.switch = function(engine, mode)
        _G.mode = mode or "ok"
        require("mdview.config").defaults.browser.display_lang_engine = engine
        _G.mark, _G.msg_mark, _G.asked_mark = #_G.got, #_G.msgs, #_G.asked
        vim.cmd("MDView lang en")
      end]],
      timeout = 30000,
      note = "language.nvim with DeepL configured without a key, the real relay, display language en",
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

    -- DeepL without a key
    { wait = [[_G.said("the preview shows the original") >= 1]], timeout = 20000, note = "DeepL without a key" },
    { wait = [[_G.original_since(0)]], timeout = 20000, note = "the tab shows the original" },
    {
      expect = [[_G.said("deepl") >= 1 and #_G.asked == 0]],
      note = "the message names the engine; no other engine was asked in its place",
    },
    { lua = [[vim.wait(1500)]], timeout = 5000, note = "time for a second message, if one came" },
    { expect = [[_G.said("the preview shows the original") == 1]], note = "said once" },

    -- the ai engine with a provider outside the policy
    { lua = [[_G.switch("ai")]] },
    {
      wait = [[_G.said("allow-list", _G.msg_mark) >= 1]],
      timeout = 20000,
      note = "the provider outside ai.nvim's policy is named",
    },
    { wait = [[_G.original_since(_G.mark)]], timeout = 20000, note = "the tab shows the original" },
    { lua = [[vim.wait(1500)]], timeout = 5000, note = "time for a second message, if one came" },
    {
      expect = [[_G.said("allow-list", _G.msg_mark) == 1 and _G.ai_calls == 0 and #_G.asked == _G.asked_mark]],
      note = "said once; nothing went to ai.nvim, and no other engine took the text",
    },

    -- the ai engine without ai.nvim
    {
      lua = [[package.loaded["ai"], package.loaded["ai.bulk"] = nil, nil
      package.preload["ai"] = function() error("module 'ai' not found (sheet: ai.nvim absent)") end
      _G.switch("ai")]],
    },
    {
      wait = [[_G.said("needs ai.nvim", _G.msg_mark) >= 1]],
      timeout = 20000,
      note = "without ai.nvim the ai engine says so",
    },
    { wait = [[_G.original_since(_G.mark)]], timeout = 20000, note = "the tab shows the original" },
    { lua = [[vim.wait(1500)]], timeout = 5000, note = "time for a second message, if one came" },
    {
      expect = [[_G.said("needs ai.nvim", _G.msg_mark) == 1 and #_G.asked == _G.asked_mark]],
      note = "said once; no other engine took the text (no silent fallback)",
    },
    { lua = [[package.preload["ai"] = nil]] },

    -- an engine that breaks off mid-run
    { lua = [[_G.switch("custom", "abort")]] },
    {
      wait = [[_G.said("connection reset", _G.msg_mark) >= 1]],
      timeout = 20000,
      note = "the engine's own reason is in the message",
    },
    { wait = [[_G.original_since(_G.mark)]], timeout = 20000, note = "the tab shows the original, not half of it" },
    { lua = [[vim.wait(1500)]], timeout = 5000, note = "time for a second message, if one came" },
    {
      expect = [[_G.said("connection reset", _G.msg_mark) == 1 and _G.said("stay original", _G.msg_mark) == 1
        and #_G.asked > _G.asked_mark]],
      note = "said once (the paragraphs stay original); the engine was asked",
    },

    -- a run in flight, cancelled
    { lua = [[vim.fn.delete(_G.pidfile); _G.switch("custom", "slow")]] },
    {
      wait = [[vim.fn.filereadable(_G.pidfile) == 1 and vim.fn.readfile(_G.pidfile)[1] ~= nil]],
      timeout = 20000,
      note = "the engine is running",
    },
    { lua = [[_G.pid = tonumber(vim.fn.readfile(_G.pidfile)[1]); _G.mark, _G.msg_mark = #_G.got, #_G.msgs]] },
    { expect = [[vim.uv.kill(_G.pid, 0) == 0]], note = "its process is alive" },
    { keys = ":MDView lang off<CR>" },
    { wait = [[_G.original_since(_G.mark)]], timeout = 10000, note = "off shows the original at once" },
    {
      wait = [[(vim.uv.kill(_G.pid, 0)) ~= 0]],
      timeout = 3000,
      note = "the engine process was ended",
    },
    { lua = [[vim.wait(3000)]], timeout = 6000, note = "time for a late answer, if one came" },
    {
      expect = [[_G.original_since(_G.mark) and _G.said("display_lang", _G.msg_mark) == 0]],
      note = "no late translation and no error after the cancel",
    },
    { lua = [[_G.tab:kill(9)]] },
  },
}
