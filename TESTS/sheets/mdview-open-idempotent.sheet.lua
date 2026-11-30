-- `require("mdview").open({ render = … })` opens a generated view once (task
-- mdview.nvim/abnahme-post-body-ueber-stdin-grosser-puffer-und-idempotente, mdview.nvim@6206ae6). The real relay of
-- this checkout (TESTS/sheets/_relay.lua); the browser is the recording stand-in `mdview-sheet-browser`, so every new
-- tab is one call of it; an open tab is the stand-in TESTS/sheets/tab_standin.mjs joined to its room over /ws, which
-- is what the relay counts as a tab.
-- * "reuse": mdview opened a tab for the document doc.md; `open` of a view brings the view into that one tab (no browser call),
--   and a second `open` does the same again.
-- * "new_tab": the first `open` of a view starts a tab for it (one browser call); once that tab is there a second
--   `open` sends the view into it again and starts no other.
local VIEW = '"# Sheet view", "", "VIEW-MARKER-"'

return {
  id = "mdview.open-idempotent",
  title = "mdview: open of a generated view uses the open tab, under reuse and under new_tab",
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
      _G.tabs = {}
      _G.join = function(name, key)
        local token = require("mdview.core.state").get_token() or ""
        local port = vim.g.mdview_server_port or _G.port
        local got = {}
        _G.tabs[name] = { got = got }
        _G.tabs[name].job = vim.system(
          { "node", vim.fn.getcwd() .. "/TESTS/sheets/tab_standin.mjs", tostring(port), token, key },
          { text = true, stdout = function(_, data)
            for line in (data or ""):gmatch("[^\n]+") do
              local ok, msg = pcall(vim.json.decode, line)
              if ok then got[#got + 1] = msg end
            end
          end }
        )
      end
      _G.saw = function(name, marker)
        local n = 0
        for _, m in ipairs(_G.tabs[name].got) do
          if m.tail:find(marker, 1, true) then n = n + 1 end
        end
        return n
      end
      _G.view = function(tag)
        vim.cmd("enew")
        local buf = vim.api.nvim_get_current_buf()
        _G.views = _G.views or {}
        _G.views[tag] = buf
        return require("mdview").open({
          name = "sheet://" .. tag .. ".md",
          render = function() return { ]] .. VIEW .. [[ .. tag } end,
        })
      end
      _G.again = function(tag)
        vim.api.nvim_set_current_buf(_G.views[tag])
        return require("mdview").open({ render = function() return { ]] .. VIEW .. [[ .. tag } end })
      end
      _G.behavior = function(b) require("mdview.config.browser").defaults.behavior = b end]],
      timeout = 30000,
      note = "the real relay, no browser of its own; tab stand-ins and a view maker ready",
    },
    { expect = [[_G.open_doc()]], note = "the Markdown document is open" },
    { keys = ":MDView start<CR>", note = "start the preview" },
    { wait = [[_G.relay_ready()]], timeout = 15000, note = "the relay is up" },
    {
      lua = [[assert(require("mdview").open())]],
      timeout = 30000,
      note = "mdview opens a tab for doc.md (the stand-in browser)",
    },
    { wait = [[#_G.browser() == 1]], timeout = 15000, note = "one browser call" },
    {
      lua = [[_G.doc_key = require("mdview.core.state").get_preview_key()
      assert(_G.doc_key, "no preview key after open")
      _G.join("doc", _G.doc_key)]],
      timeout = 30000,
      note = "that tab is there and shows doc.md",
    },
    { wait = [[#_G.tabs.doc.got > 0]], timeout = 10000, note = "the tab got doc.md" },

    -- reuse
    { lua = [[_G.behavior("reuse"); _G.calls0 = #_G.browser()]] },
    { lua = [[assert(_G.view("reuse"))]], timeout = 30000, note = "open a view under reuse" },
    {
      wait = [[_G.saw("doc", "VIEW-MARKER-reuse") >= 1]],
      timeout = 15000,
      note = "the view comes into the one tab that showed doc.md",
    },
    { expect = [[#_G.browser() == _G.calls0]], note = "no browser was started for it" },
    { lua = [[assert(_G.again("reuse"))]], timeout = 30000, note = "open it a second time" },
    { wait = [[_G.saw("doc", "VIEW-MARKER-reuse") >= 2]], timeout = 15000, note = "it is sent into that tab again" },
    {
      expect = [[#_G.browser() == _G.calls0 and _G.heard("the view is already open in a tab")]],
      note = "still no browser; it says the view is already open",
    },

    -- new_tab
    { lua = [[_G.behavior("new_tab"); _G.calls1 = #_G.browser()]] },
    { lua = [[assert(_G.view("newtab"))]], timeout = 30000, note = "open another view under new_tab" },
    { wait = [[#_G.browser() == _G.calls1 + 1]], timeout = 15000, note = "a tab is started for it" },
    {
      lua = [[_G.join("view", require("mdview.helper.target_key").resolve(_G.views.newtab))]],
      timeout = 30000,
      note = "that tab is there",
    },
    { wait = [[_G.saw("view", "VIEW-MARKER-newtab") >= 1]], timeout = 15000, note = "and shows the view" },
    { lua = [[assert(_G.again("newtab"))]], timeout = 30000, note = "open it a second time" },
    { wait = [[_G.saw("view", "VIEW-MARKER-newtab") >= 2]], timeout = 15000, note = "the tab gets it again" },
    { expect = [[#_G.browser() == _G.calls1 + 1]], note = "and no second tab is started" },

    {
      lua = [[for _, t in pairs(_G.tabs) do t.job:kill(9) end]],
      timeout = 30000,
    },
    { keys = ":MDView stop<CR>", note = "stop the preview" },
    { wait = [[require("mdview.core.state").get_server() == nil]], timeout = 5000, note = "the session is gone" },
  },
}
