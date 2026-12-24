-- The default `browser.keycast.scope = "normal"`: keys of Normal mode go to the tab, nothing that is typed does; and
-- `:MDView overlay keycast off` tells the tab to drop the pill at once and sends no key after it, not even a batch that
-- was still waiting. Every message a tab gets is read by the tab stand-in, as in mdview-keycast-secrets.
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- Not here: that the page takes the pill away on that message (TESTS/client/keycastOverlay.dom.test.ts), and the answer
-- to a confirm(), which a headless editor never gives to `vim.on_key` (TESTS/CHECK.md).
-- below .deps/ in CI, else beside the checkout
local UI =
  [[(function(n) local d = vim.fs.joinpath(vim.fn.getcwd(), ".deps", n) return vim.uv.fs_stat(d) and d or vim.fs.joinpath(vim.fs.dirname(vim.fn.getcwd()), n) end)("ui.nvim")]]

return {
  id = "mdview.keycast-scope",
  title = "mdview: the default keycast scope sends Normal-mode keys only, and off ends it at once",
  task = "mdview.nvim/abnahme-runde-mdview-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 30, cols = 120 } },
  fakes = { "mdview-sheet-browser" },
  prompts = "real",
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua").relay_kind() ~= nil]],
      reason = "neither the relay of this checkout nor node for its stand-in",
    },
    { lua = [[vim.fn.executable("node") == 1]], reason = "no node for the tab stand-in" },
    {
      lua = "vim.uv.fs_stat(vim.fs.joinpath(" .. UI .. ', "lua/ui/screenkey/init.lua")) ~= nil',
      reason = "no checkout of ui.nvim in .deps/ or beside this one",
    },
  },
  steps = {
    {
      lua = "vim.opt.rtp:prepend(" .. UI .. ")" .. [[
      _G.relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")
      _G.relay.setup({ either = true, browser = { overlays = { keycast = true } } })
      -- Everything the pill was ever told, one batch after the other.
      _G.keys = function()
        local out = {}
        for _, m in ipairs(_G.t.got) do
          if m.kind == 8 then out[#out + 1] = vim.json.decode(m.text).text end
        end
        return table.concat(out, "\n")
      end
      _G.kept = function(text)
        return not _G.keys():find(text:sub(1, 3), 1, true) and not _G.keys():find(text:sub(-3), 1, true)
      end
      _G.told_off = function()
        local m = _G.t.last(5)
        local overlay = m and m.text and vim.json.decode(m.text).overlay
        return overlay ~= nil and overlay.name == "keycast" and overlay.on == false
      end
      -- Off: milliseconds until the tab knows.
      _G.off_ms = function()
        local t0 = vim.uv.hrtime()
        vim.cmd("MDView overlay keycast off")
        assert(vim.wait(10000, _G.told_off, 5), "the tab was never told")
        return (vim.uv.hrtime() - t0) / 1e6
      end]],
      timeout = 30000,
      note = "mdview with the keycast overlay on, no scope set",
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000 },
    { input = "ggjj" },
    { wait = [[_G.keys():match("jj%s*$") ~= nil]], timeout = 5000, note = "keys of Normal mode are shown" },
    { input = "oxqzinsert" },
    { wait = [[_G.buf_has("xqzinsert")]], timeout = 5000 },
    { expect = [[_G.quiet(_G.t) and _G.kept("xqzinsert")]], timeout = 8000, note = "typed text is not" },
    { input = "<Esc>" },
    { wait = [[vim.api.nvim_get_mode().mode == "n"]] },
    { input = ":let g:typed = 'wvjcmdkfw'<CR>" },
    { wait = [[vim.g.typed == "wvjcmdkfw"]], timeout = 5000 },
    { expect = [[_G.quiet(_G.t) and _G.kept("wvjcmdkfw")]], timeout = 8000, note = "a command line neither" },
    { input = ":lua _G.pw = vim.fn.inputsecret('pw: ')<CR>" },
    { lua = [[vim.wait(300)]] },
    { input = "zqkhunter<CR>" },
    { wait = [[_G.pw == "zqkhunter"]], timeout = 5000 },
    { expect = [[_G.quiet(_G.t) and _G.kept("zqkhunter")]], timeout = 8000, note = "nor a password" },

    { input = "ggjj" },
    { wait = [[_G.keys():match("jj%s*$") ~= nil]], timeout = 5000 },
    { measure = [[_G.off_ms()]], name = "overlay off until the tab knows", unit = "ms", max = 3000, timeout = 20000 },
    { lua = [[_G.batches = _G.keys()]] },
    { input = "kkkk" },
    { expect = [[_G.holds(1000, "_G.keys() == _G.batches")]], timeout = 5000, note = "no key comes after it" },
    { keys = ":MDView overlay keycast on<CR>" },
    { input = "ggjj" },
    { wait = [[_G.keys() ~= _G.batches]], timeout = 5000, note = "on again" },
    { lua = [[assert(_G.quiet(_G.t)); _G.batches = _G.keys()]], timeout = 8000 },
    -- Set before the keys come, and due before the 120 ms of their batch: whatever the load, off is first.
    { lua = [[vim.defer_fn(function() vim.cmd("MDView overlay keycast off") end, 90)]] },
    { input = "kk", note = "two keys, and off before their batch is sent" },
    { wait = [[_G.told_off()]], timeout = 5000 },
    { expect = [[_G.holds(1000, "_G.keys() == _G.batches")]], timeout = 5000, note = "they are not sent any more" },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
  },
}
