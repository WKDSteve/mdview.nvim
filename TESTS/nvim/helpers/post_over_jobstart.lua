---@module 'tests.nvim.helpers.post_over_jobstart'
-- Puts the requests of relay_http (pushes and polls) back onto
-- `vim.fn.jobstart`, for the specs that stub it to record each one and decide
-- when it ends (order, lanes, failures).
-- The transport itself (adapter/relay_http.post_async) is tested in
-- relay_http_spec. Call once at the top of a spec file (each runs in an editor
-- of its own).

local function lines(data)
  local out = {}
  for _, line in ipairs(data or {}) do
    if line ~= "" then
      out[#out + 1] = line
    end
  end
  return #out > 0 and out or nil
end

return function()
  require("mdview.adapter.relay_http").get_async = function(url, timeout_ms, cb)
    local out
    local args = { "curl", "-sS", "--max-time", tostring(timeout_ms / 1000), url }
    local ok, jid = pcall(vim.fn.jobstart, args, {
      stdout_buffered = true,
      on_stdout = function(_, data)
        out = lines(data)
      end,
      on_exit = function(_, code)
        cb(code, out)
      end,
    })
    if not ok or type(jid) ~= "number" or jid <= 0 then
      cb(-1, nil)
    end
  end
  require("mdview.adapter.relay_http").post_async = function(url, body, timeout_ms, cb)
    local out, err
    local args = { "curl", "-sS", "-X", "POST", url, "--max-time", tostring(timeout_ms / 1000) }
    local ok, jid = pcall(vim.fn.jobstart, args, {
      stdout_buffered = true,
      stderr_buffered = true,
      on_stdout = function(_, data)
        out = lines(data)
      end,
      on_stderr = function(_, data)
        err = lines(data)
      end,
      on_exit = function(_, code)
        cb(code, out, err)
      end,
    })
    if not ok or type(jid) ~= "number" or jid <= 0 then
      cb(-1, nil, { "could not start curl: " .. tostring(jid) })
      return
    end
    pcall(vim.fn.chansend, jid, body)
    pcall(vim.fn.chanclose, jid, "stdin")
  end
end
