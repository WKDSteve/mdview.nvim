---@module 'tests.nvim.orphan_tab_spec'
-- The tab of an ended session is offered the next preview: only a hash of the
-- token is kept, nothing is asked when no tab can be waiting, and the launcher
-- opens a browser only when none took the offer.

---@diagnostic disable: undefined-global, duplicate-set-field

local orphan = require("mdview.core.orphan_tab")
local relay_http = require("mdview.adapter.relay_http")
local bcfg = require("mdview.config.browser")

local features = require("mdview.core.features")
local real_missing = features.missing

local PORT = 43571
local URL = "http://localhost:43571/?key=%2Fa.md&token=new-token&theme=github"

local orig = {}
local requests, answer

local function claim(url)
  local result
  orphan.claim(PORT, "new-token", url or URL, function(taken)
    result = taken
  end)
  vim.wait(3000, function()
    return result ~= nil
  end, 20)
  return result
end

describe("the tab of an ended session", function()
  before_each(function()
    -- Neither a local build nor the pinned release of this machine matters here.
    features.missing = function()
      return {}, "v9.9.9"
    end
    orig = {
      file = orphan.file,
      request = relay_http.request_sync,
      reuse = bcfg.defaults.reuse_orphan_tab,
      mode = bcfg.defaults.open_mode,
    }
    local path = vim.fn.tempname() .. "/orphan_tabs"
    orphan.file = function()
      return path
    end
    bcfg.defaults.reuse_orphan_tab, bcfg.defaults.open_mode = true, "default"
    requests, answer = {}, '{"taken":true}'
    relay_http.request_sync = function(port, method, target)
      requests[#requests + 1] = { port = port, method = method, target = target }
      return answer
    end
  end)

  after_each(function()
    features.missing = real_missing
    orphan.file = orig.file
    relay_http.request_sync = orig.request
    bcfg.defaults.reuse_orphan_tab, bcfg.defaults.open_mode = orig.reuse, orig.mode
  end)

  it("is off with a release that has the old handover", function()
    features.missing = function()
      return { { id = "tab_reuse" } }, "v0.4.7"
    end
    assert.is_false(orphan.enabled())
  end)

  it("keeps hashes of the token, never the token", function()
    orphan.remember("old-token", PORT)
    local text = table.concat(vim.fn.readfile(orphan.file()), "\n")
    assert.is_nil(text:find("old-token", 1, true))
    assert.are.same({ vim.fn.sha256("id:old-token") .. "." .. vim.fn.sha256("key:old-token") }, orphan.candidates(PORT))
    assert.are.same({}, orphan.candidates(PORT + 1))
  end)

  it("asks nothing and answers at once when no session ended on this port", function()
    assert.is_false(claim())
    assert.are.equal(0, #requests)
  end)

  it("offers the new preview with the hashes of the ended session", function()
    orphan.remember("old-token", PORT)
    assert.is_true(claim())
    assert.are.equal(1, #requests)
    assert.are.equal("POST", requests[1].method)
    assert.is_truthy(requests[1].target:find("accept=" .. vim.fn.sha256("id:old-token") .. ".", 1, true))
    -- the query of the new URL travels as one value
    assert.is_truthy(requests[1].target:find("url=%%3[Ff]key"))
    assert.is_nil(requests[1].target:find("&theme=github", 1, true))
  end)

  it("keeps asking for about a second while no tab has connected", function()
    orphan.remember("old-token", PORT)
    answer = '{"taken":false}'
    assert.is_false(claim())
    assert.is_true(#requests > 2, tostring(#requests))
  end)

  it("gives up at once with a relay that has no such route", function()
    orphan.remember("old-token", PORT)
    answer = "404 page not found"
    assert.is_false(claim())
    assert.are.equal(1, #requests)
  end)

  it("is dropped when the session ends while it waits", function()
    local state = require("mdview.core.state")
    local previous = state.set_token("new-token")
    orphan.remember("old-token", PORT)
    answer = '{"taken":false}'
    local called = false
    orphan.claim(PORT, "new-token", URL, function()
      called = true
    end)
    state.set_token(nil)
    vim.wait(1500, function()
      return called
    end, 20)
    state.set_token(previous)
    assert.is_false(called)
    assert.are.equal(1, #requests)
  end)

  it("does nothing when it is switched off", function()
    orphan.remember("old-token", PORT)
    bcfg.defaults.reuse_orphan_tab = false
    assert.is_false(claim())
    assert.are.equal(0, #requests)
  end)
end)
