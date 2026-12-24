-- @cache-inputs TESTS/sheets/
---@module 'tests.nvim.sheet_relay_guard_spec'
-- What the helpers of the relay sheets (TESTS/sheets/_relay.lua) do when a sheet goes wrong: the detached relay of
-- `:MDView standalone` ends with the sheet's editor however that one ends, and a wrong number of browser calls is
-- reported with the calls. The "relay" is a Neovim that waits; no relay and no browser is started.

---@diagnostic disable: undefined-global

local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h"))

describe("a relay sheet that goes wrong", function()
  local globals, procs, notify

  before_each(function()
    globals, procs, notify = {}, {}, vim.notify
    for k in pairs(_G) do
      globals[k] = true
    end
  end)

  after_each(function()
    for _, p in ipairs(procs) do
      pcall(p.kill, p, 9)
      p:wait(5000)
    end
    vim.notify = notify
    for k in pairs(_G) do
      if not globals[k] then
        _G[k] = nil
      end
    end
  end)

  ---A Neovim that runs `code` and then waits; `ended()` once it is gone.
  ---@param code string
  ---@param ... string its `arg`
  ---@return vim.SystemObj proc
  ---@return fun(): boolean ended
  ---@return string[] said its output so far
  local function waiting(code, ...)
    local script = vim.fn.tempname() .. ".lua"
    vim.fn.writefile(vim.split(code .. "\nvim.wait(60000, function() return false end)", "\n"), script)
    local gone, said = false, {}
    local cmd = { vim.v.progpath, "-n", "-i", "NONE", "-u", "NONE", "--cmd", "set rtp+=" .. root, "-l", script, ... }
    local function hear(_, data)
      said[#said + 1] = data
    end
    local proc = vim.system(cmd, { cwd = root, stdout = hear, stderr = hear }, function()
      gone = true
    end)
    procs[#procs + 1] = proc
    return proc, function()
      return gone
    end, said
  end

  -- An editor that has heard the message of `:MDView standalone` about `relay`; `owner`: another editor runs the sheet.
  local function heard_by(relay, owner)
    local ready = vim.fn.tempname()
    local proc, _, said = waiting(
      [[vim.g.mdview_sheet_editor = tonumber(arg[3])
      dofile("TESTS/sheets/_relay.lua").guard(tonumber(arg[1]))
      vim.fn.writefile({}, arg[2])]],
      tostring(relay.pid),
      ready,
      owner and tostring(owner.pid) or ""
    )
    assert(
      vim.wait(20000, function()
        return vim.uv.fs_stat(ready) ~= nil
      end, 20),
      "the guard was not started: " .. table.concat(said)
    )
    return proc
  end

  it("a killed editor takes the relay it started along, and nothing else", function()
    local relay, relay_ended = waiting("")
    local _, other_ended = waiting("")
    local editor = heard_by(relay)
    assert(not relay_ended(), "the relay was ended while the sheet ran")
    editor:kill(9)
    assert(vim.wait(10000, relay_ended, 20), "the relay still runs")
    assert(not other_ended(), "another process was ended")
  end)

  it("a relay a second editor started stays until the sheet's editor is gone", function()
    local relay, relay_ended = waiting("")
    local sheet = waiting("")
    local second = heard_by(relay, sheet)
    second:kill(9)
    assert(not vim.wait(1500, relay_ended, 20), "the relay ended with the second editor")
    sheet:kill(9)
    assert(vim.wait(10000, relay_ended, 20), "the relay still runs")
  end)

  it("the message of :MDView standalone is what sets the guard", function()
    local relay = dofile(root .. "/TESTS/sheets/_relay.lua")
    local pids = {}
    relay.guard = function(pid)
      pids[#pids + 1] = pid
    end
    local mdview = package.loaded["mdview"]
    package.loaded["mdview"] = { setup = function() end }
    local swapfile, shortmess = vim.o.swapfile, vim.o.shortmess
    relay.setup({})
    package.loaded["mdview"] = mdview
    vim.o.swapfile, vim.o.shortmess = swapfile, shortmess
    vim.notify("[mdview] opened preview: http://localhost:1/")
    vim.notify("[mdview] standalone preview started (pid 4242) for doc.md\nOpen: http://localhost:1/")
    vim.fn.delete(vim.g.mdview_sheet_fixture, "rf")
    vim.g.mdview_sheet_fixture = nil
    assert.are.same({ 4242 }, pids)
  end)

  it("a wrong number of browser calls names the calls and hides the token", function()
    dofile(root .. "/TESTS/sheets/_relay.lua")
    local calls = { { argv = { "--new-window", "http://localhost:1/?key=/a.md&token=secret&theme=github" } } }
    _G.browser = function()
      return calls
    end
    _G.msgs = { { msg = "[mdview] failed to open browser: no such\nprogram" } }
    assert(_G.browser_calls(1))
    assert.are.equal(false, _G.browser_calls(2, 60000))

    local ok, err = pcall(_G.browser_calls, 2)
    assert(not ok, "one call passed for two")
    for _, part in ipairs({
      "started 1 times, not 2 |",
      "call 1: --new-window http://localhost:1/?key=/a.md&token=...&theme=github",
      "session attached: false",
      "message: [mdview] failed to open browser: no such program",
    }) do
      assert(err:find(part, 1, true), part .. " is missing in: " .. err)
    end
    assert(not err:find("secret", 1, true), err)

    calls[2], calls[3] = calls[1], calls[1]
    ok, err = pcall(_G.browser_calls, 2, 60000)
    assert(not ok and err:find("started 3 times, not 2", 1, true), "too many calls passed: " .. tostring(err))
  end)
end)
