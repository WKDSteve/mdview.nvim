-- Ten buffers in the buffer bar and in the group bar: what the tab is sent, and its clicks on the last one.
-- With the relay of this checkout, or without one with its stand-in (TESTS/sheets/_relay.lua, `either`).
-- Not here: that ten buttons fit, wrap or scroll in the page. mdview.bars-page and TESTS/client/bufferBar.dom.test.ts
-- draw the bars with a few buffers; how ten look stays by hand.
local files = {}
for i = 1, 9 do
  files[i] = '["n' .. i .. '.md"] = { "# N' .. i .. '", "", "text of n' .. i .. '" }'
end
local list = files[1]
for i = 2, 9 do
  list = list .. ", " .. files[i]
end

return {
  id = "mdview.ten-buffers",
  title = "mdview: ten buffers are in both bars, in one order, and the last one can be clicked, moved and closed",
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
      _G.relay.setup({ either = true, browser = { buffer_bar = true, group_bar = true }, files = { ]]
        .. list
        .. [[ } })
      -- The names in the last list of each bar the tab got ("buffers", "groups"), in order.
      _G.bar = function(name)
        for i = #_G.t.got, 1, -1 do
          local m = _G.t.got[i]
          local ok, msg = pcall(vim.json.decode, m.kind == 5 and m.text or "")
          if ok and type(msg[name]) == "table" then
            local out = {}
            for _, entry in ipairs(name == "groups" and msg.groups[1].buffers or msg.buffers) do
              out[#out + 1] = entry.name .. (entry.current and "*" or "")
            end
            return table.concat(out, " ")
          end
        end
        return ""
      end
      _G.both = function(want) return _G.bar("buffers") == want and _G.bar("groups") == want end
      _G.id = function(name) return vim.fn.bufnr(_G.at(name)) end]],
      timeout = 30000,
    },
    { measure = [[_G.relay_is_real and 1 or 0]], name = "real relay (1) or stand-in (0)" },
    { expect = [[_G.open_doc()]] },
    { keys = ":MDView start<CR>" },
    { wait = [[_G.relay_ready() and #_G.browser() == 1]], timeout = 15000 },
    { lua = [[_G.t = _G.tab(_G.at("doc.md"))]], timeout = 30000 },
    { wait = [[_G.t.shows("text")]], timeout = 10000 },
    { lua = [[for i = 1, 9 do _G.edit("n" .. i .. ".md") end; _G.edit("doc.md")]], note = "nine more files" },
    {
      wait = [[_G.both("doc.md* n1.md n2.md n3.md n4.md n5.md n6.md n7.md n8.md n9.md")]],
      timeout = 10000,
      note = "all ten are in both bars, in the order of :ls",
    },
    { lua = [[_G.page("nav", "mdview-tab:b" .. _G.id("n9.md"))]], note = "a click on the last in the buffer bar" },
    { wait = [[vim.api.nvim_buf_get_name(0) == _G.at("n9.md")]], timeout = 5000 },
    { wait = [[_G.t.shows("text of n9")]], timeout = 10000, note = "the tab shows it" },
    {
      wait = [[_G.both("doc.md n1.md n2.md n3.md n4.md n5.md n6.md n7.md n8.md n9.md*")]],
      timeout = 5000,
      note = "and both bars mark it",
    },
    {
      lua = [[_G.page("nav", ("mdview-tab:%d/%d"):format(vim.api.nvim_get_current_tabpage(), _G.id("n5.md")))]],
      note = "a click on the sixth in the group bar",
    },
    { wait = [[_G.t.shows("text of n5")]], timeout = 10000 },
    {
      lua = [[_G.page("nav", ("mdview-tab:move:%d:%d"):format(_G.id("n9.md"), _G.id("doc.md")))]],
      note = "the last one dragged to the front",
    },
    {
      wait = [[_G.both("n9.md doc.md n1.md n2.md n3.md n4.md n5.md* n6.md n7.md n8.md")]],
      timeout = 5000,
      note = "stands there in both",
    },
    { lua = [[_G.page("nav", "mdview-tab:close:" .. _G.id("n9.md"))]], note = "and closed" },
    {
      wait = [[_G.both("doc.md n1.md n2.md n3.md n4.md n5.md* n6.md n7.md n8.md")]],
      timeout = 5000,
      note = "is gone from both",
    },
    { lua = [[_G.t.job:kill(9)]] },
    { keys = ":MDView stop<CR>" },
    { wait = [[not _G.listening(_G.port)]], timeout = 5000 },
  },
}
