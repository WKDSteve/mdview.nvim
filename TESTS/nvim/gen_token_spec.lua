---@module 'tests.nvim.gen_token_spec'
-- The session token keeps other local processes out of the preview, so it must
-- not be possible to work it out. It used to come from math.random, seeded with
-- the clock. No process is started: the spawns are stand-ins.

---@diagnostic disable: undefined-global, duplicate-set-field

local config = require("mdview.config")
local detached = require("mdview.adapter.detached")
local gen_token = require("mdview.helper.gen_token")
local prewarm = require("mdview.adapter.prewarm")
local runner = require("mdview.adapter.runner")
local server_args = require("mdview.adapter.server_args")
local standalone = require("mdview.bindings.usrcmds.standalone")
local start = require("mdview.bindings.usrcmds.start")
local state = require("mdview.core.state")

describe("the session token", function()
  local undo

  local function swap(tbl, key, value)
    local old = tbl[key]
    undo[#undo + 1] = function()
      tbl[key] = old
    end
    tbl[key] = value
  end

  before_each(function()
    undo = {}
  end)

  after_each(function()
    for i = #undo, 1, -1 do
      undo[i]()
    end
  end)

  it("does not follow from math.randomseed and the clock", function()
    swap(vim.uv, "hrtime", function()
      return 1
    end)
    math.randomseed(1)
    local one = gen_token()
    math.randomseed(1)
    local two = gen_token()
    math.randomseed(os.time())
    assert.are_not.equal(one, two)
  end)

  it("is the system's random bytes, at least 16, as 64 lower case hex digits", function()
    local bytes
    local random = vim.uv.random
    swap(vim.uv, "random", function(n)
      bytes = random(n)
      return bytes
    end)
    local token = gen_token()
    assert.is_truthy(token:match("^[0-9a-f]+$"), token)
    assert.are.equal(64, #token)
    assert.is_truthy(bytes, "vim.uv.random was not asked")
    assert.is_true(#bytes >= 16)
    assert.are.equal(vim.text.hexencode(bytes):lower(), token)
  end)

  for how, random in pairs({
    ["an error value"] = function()
      return nil, "ENOSYS: function not implemented", "ENOSYS"
    end,
    ["a raised error"] = function()
      error("ENOSYS: function not implemented")
    end,
    ["too few bytes"] = function()
      return "ENOSYS"
    end,
  }) do
    it("without random bytes nothing starts: " .. how, function()
      local said, spawned = {}, 0
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      local bin = dir .. "/relay" .. (vim.fn.has("win32") == 1 and ".exe" or "")
      vim.fn.writefile({ "" }, bin)
      vim.uv.fs_chmod(bin, 493)
      undo[#undo + 1] = function()
        vim.fn.delete(dir, "rf")
      end
      swap(vim.uv, "random", random)
      swap(vim, "notify", function(msg, level)
        said[#said + 1] = { msg = tostring(msg), level = level }
      end)
      swap(config.defaults, "dev", { binary_path = bin, web_root = dir })
      swap(prewarm, "_wanted", false)
      swap(config.defaults, "standalone", { binary_path = bin })
      swap(server_args, "local_built_binary", function()
        return bin
      end)
      swap(server_args, "warn_mismatch_once", function() end)
      swap(runner, "start_server", function()
        spawned = spawned + 1
      end)
      swap(detached, "spawn", function()
        spawned = spawned + 1
        return 4242
      end)
      swap(detached, "resolve_target", function()
        return "/work/notes.md"
      end)
      swap(vim, "system", function(_, _, on_exit)
        on_exit({ code = 2, stdout = "", stderr = "-watch string" })
      end)
      local token = state.get_token()
      undo[#undo + 1] = function()
        state.set_token(token)
      end

      --- The error of `run`, once it said one or spawned something.
      local function refusal(run)
        said = {}
        run()
        local text
        vim.wait(1000, function()
          for _, m in ipairs(said) do
            text = m.level == vim.log.levels.ERROR and m.msg or text
          end
          return text ~= nil or spawned > 0
        end, 5)
        return text or ""
      end

      for name, run in pairs({
        [":MDView start"] = function()
          start.run({})
        end,
        [":MDView standalone"] = function()
          standalone.run(nil, true)
        end,
      }) do
        local text = refusal(run)
        assert.are.equal(0, spawned, name .. " started a relay")
        assert.is_truthy(text:find("random source failed", 1, true), name .. " said: " .. text)
        assert.are.equal(how ~= "too few bytes", text:find("ENOSYS", 1, true) ~= nil, text)
      end
      assert.is_nil(state.get_server())
      assert.are.equal(token, state.get_token())
    end)
  end
end)
