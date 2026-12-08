---@module 'tests.nvim.ws_client_transport_spec'
-- Verifies the transport-level failure paths of mdview.adapter.ws_client that
-- need no relay. Its requests go over libuv (adapter/relay_http): no curl and
-- no process, and a relay that is not there is a failure, never a success.
--
-- vim.fn.executable / vim.fn.system / vim.fn.jobstart are Neovim globals, so
-- they are stubbed directly (same pattern as health_spec.lua).

---@diagnostic disable: undefined-global, duplicate-set-field

-- A private instance: line_diff_transport_spec.lua replaces ws.send_markdown
-- on the shared module for the rest of the run, and this spec needs the real
-- one. The shared instance is put back so nothing else notices.
local shared = package.loaded["mdview.adapter.ws_client"]
package.loaded["mdview.adapter.ws_client"] = nil
local ws = require("mdview.adapter.ws_client")
package.loaded["mdview.adapter.ws_client"] = shared

--- Run `fn` with curl reported as missing and every subprocess entry point
--- armed to fail the test if reached.
---@param fn fun(echoed: string[])
local function without_curl(fn)
  local orig_executable, orig_system, orig_jobstart, orig_echo =
    vim.fn.executable, vim.fn.system, vim.fn.jobstart, vim.api.nvim_echo
  local echoed = {}
  vim.fn.executable = function(name)
    if name == "curl" then
      return 0
    end
    return orig_executable(name)
  end
  vim.fn.system = function()
    error("vim.fn.system must not be reached without curl")
  end
  vim.fn.jobstart = function()
    error("vim.fn.jobstart must not be reached without curl")
  end
  vim.api.nvim_echo = function(chunks)
    for _, chunk in ipairs(chunks) do
      echoed[#echoed + 1] = chunk[1]
    end
  end

  local ok, err = pcall(fn, echoed)

  vim.fn.executable, vim.fn.system, vim.fn.jobstart, vim.api.nvim_echo =
    orig_executable, orig_system, orig_jobstart, orig_echo
  if not ok then
    error(err, 0)
  end
end

describe("ws_client.wait_ready", function()
  it("@network needs no curl, and gives up with cb(false) on a relay that is not there", function()
    without_curl(function()
      ws.reset_ready()
      vim.g.mdview_server_port = 1 -- nothing listens there
      local result = "not called"
      ws.wait_ready(function(ok)
        result = ok
      end, 100)
      vim.wait(8000, function()
        return result ~= "not called"
      end, 10)
      vim.g.mdview_server_port = nil

      assert.is_false(result)
      assert.is_false(ws._ready)
    end)
  end)
end)

describe("ws_client pushes", function()
  it("@network need no curl and start no process", function()
    without_curl(function()
      local got
      vim.g.mdview_server_port = 1 -- nothing listens there
      ws.send_spotlight('{"type":"spotlight"}', function(ok, err)
        got = { ok, err }
      end)
      vim.wait(5000, function()
        return got ~= nil
      end, 10)
      vim.g.mdview_server_port = nil

      assert.is_table(got, "a relay that is not there must still answer the callback")
      assert.is_false(got[1])
      assert(tostring(got[2]):find("could not connect", 1, true), "unexpected detail: " .. tostring(got[2]))
    end)
  end)
end)
