---@module 'tests.nvim.install_download_spec'
-- The release download goes through lib.nvim.net.curl.download_blocking: bounded in time and size, redirects
-- followed, and a transfer that did not end in a 2xx leaves no file at the destination (ensure_asset()'s
-- caller takes any readable file for "installed and verified"). The transfer is a stand-in: no network.

---@diagnostic disable: undefined-global

local install = require("mdview.adapter.install")
local config = require("mdview.config")
local fn = vim.fn

local orig_version = config.defaults.install.version
local saved_curl = package.loaded["lib.nvim.net.curl"]
local saved_binaries = vim.g.lib_binaries
local version = "v0.0.0-mdview-download-spec-" .. tostring((vim.uv or vim.loop).hrtime())
local dir = fn.stdpath("data") .. "/mdview/bin/" .. version

---@param stand_in fun(url: string, dest: string, opts: table): boolean, any
---@return table[] calls
local function stub(stand_in)
  local calls = {}
  package.loaded["lib.nvim.net.curl"] = {
    download_blocking = function(url, dest, opts)
      calls[#calls + 1] = { url = url, dest = dest, opts = opts }
      return stand_in(url, dest, opts)
    end,
  }
  return calls
end

---@param path string
---@param text string
local function put(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

describe("release download (lib.nvim.net.curl.download_blocking)", function()
  before_each(function()
    config.defaults.install.version = version
    vim.g.lib_binaries = nil
    fn.delete(dir, "rf")
  end)

  after_each(function()
    package.loaded["lib.nvim.net.curl"] = saved_curl
    vim.g.lib_binaries = saved_binaries
    config.defaults.install.version = orig_version
    fn.delete(dir, "rf")
  end)

  it("is bounded, follows redirects and stops at a failed transfer without a file left", function()
    local calls = stub(function(_, dest)
      put(dest, "half")
      return false, "curl: (28) Operation timed out"
    end)
    local path, err = install.ensure_binary()
    assert.is_nil(path)
    assert.is_truthy(err:find("download failed", 1, true))
    assert.is_truthy(err:find("timed out", 1, true))
    assert.equals(1, #calls)
    assert.equals(60000, calls[1].opts.timeout_ms)
    assert.equals(100 * 1024 * 1024, calls[1].opts.max_bytes)
    assert.same({ "-L" }, calls[1].opts.raw_args)
    assert.equals(0, fn.filereadable(calls[1].dest))
  end)

  it("does not take a curl or tar of the current folder for an installed one", function()
    -- `executable()` says yes for it on Windows, and no start of this plugin ever takes that file
    local lib = "lib.nvim.cross.executable"
    local real, executable, vim_health = package.loaded[lib], vim.fn.executable, vim.health
    local health = package.loaded["mdview.health"]
    local calls = stub(function()
      return false, "not reached"
    end)
    local errors = {}
    local function none() end
    package.loaded[lib] = setmetatable({
      installed = function(name)
        return name ~= "curl" and name ~= "tar"
      end,
    }, { __index = require(lib) })
    vim.fn.executable = function()
      return 1
    end
    vim.health = {
      start = none,
      ok = none,
      warn = none,
      info = none,
      error = function(msg)
        errors[#errors + 1] = msg
      end,
    }
    package.loaded["mdview.health"] = nil
    local path, err, report
    local ran, why = pcall(function()
      path, err = install.ensure_binary()
      report = table.concat(require("mdview.diagnostics").collect(), "\n")
      require("mdview.health").check()
    end)
    package.loaded[lib], vim.fn.executable, vim.health = real, executable, vim_health
    package.loaded["mdview.health"] = health
    assert.is_true(ran, tostring(why))

    assert.is_nil(path)
    assert.is_truthy(err:find("curl not found in PATH", 1, true), err)
    assert.equals(0, #calls)
    for _, name in ipairs({ "curl", "tar" }) do
      assert.is_truthy(report:find(name .. ":%s+false"), "the report names " .. name)
      assert.is_truthy(table.concat(errors, "\n"):find(name .. " not found", 1, true), "checkhealth names " .. name)
    end
  end)

  it("reports an HTTP 404 and removes the error page curl wrote", function()
    local calls = stub(function(_, dest)
      put(dest, "<html>Not Found</html>")
      return true, { status = 404, status_text = "Not Found", headers = {}, body = "" }
    end)
    local path, err = install.ensure_binary()
    assert.is_nil(path)
    assert.is_truthy(err:find("HTTP 404", 1, true))
    assert.equals(0, fn.filereadable(calls[1].dest))
  end)

  it("installs an asset whose checksum matches", function()
    local body = "mdview-server stand-in"
    stub(function(url, dest)
      if url:match("checksums%.txt$") then
        local name = install.status().binary_path:match("[^/\\]+$")
        put(dest, fn.sha256(body) .. "  " .. name .. "\n")
      else
        put(dest, body)
      end
      return true, { status = 200, status_text = "OK", headers = {}, body = "" }
    end)
    local path, err = install.ensure_binary()
    assert.is_nil(err)
    assert.equals(1, fn.filereadable(path))
  end)

  it("verifies a binary on Neovim 0.11, whose sha256 refuses the NUL bytes every binary has", function()
    local body = "a\0b"
    local sha256 = fn.sha256
    fn.sha256 = function(text)
      if text:find("\0", 1, true) then
        error("Vim:E976: Using a Blob as a String", 0)
      end
      return sha256(text)
    end
    local sum = "59b271ae1bbcb1d31d41929817f4b16fb439eb4f31520b5ad1d5ce98920a7138"
    stub(function(url, dest)
      if url:match("checksums%.txt$") then
        put(dest, sum .. "  " .. install.status().binary_path:match("[^/\\]+$") .. "\n")
      else
        put(dest, body)
      end
      return true, { status = 200, status_text = "OK", headers = {}, body = "" }
    end)
    local ran, path, err = pcall(install.ensure_binary)
    fn.sha256 = sha256
    assert.is_true(ran, path)
    assert.is_nil(err)
    assert.equals(1, fn.filereadable(path))
  end)

  --- A release whose files are `body`; `interrupt` names the transfer that Neovim does not survive.
  ---@param body string
  ---@param interrupt string|nil # "checksums" or "asset"
  local function release(body, interrupt)
    return stub(function(url, dest)
      local sums = url:match("checksums%.txt$") ~= nil
      local text = body
      if sums then
        text = fn.sha256(body) .. "  " .. install.status().binary_path:match("[^/\\]+$") .. "\n"
      end
      if interrupt == (sums and "checksums" or "asset") then
        put(dest, text:sub(1, 5))
        error("spec: Neovim ended here", 0)
      end
      put(dest, text)
      return true, { status = 200, status_text = "OK", headers = {}, body = "" }
    end)
  end

  for _, which in ipairs({ "asset", "checksums" }) do
    it("does not take a transfer that was cut off for the finished file (" .. which .. ")", function()
      release("mdview-server stand-in", which)
      assert.is_false((pcall(install.ensure_binary)))
      assert.is_false(install.status().binary_installed)
      release("mdview-server stand-in")
      local path, err = install.ensure_binary()
      assert.is_nil(err)
      assert.same({ "mdview-server stand-in" }, fn.readfile(path))
    end)
  end

  it("leaves nothing beside the installed files", function()
    release("mdview-server stand-in")
    local path = assert(install.ensure_binary())
    local names = fn.readdir(dir)
    table.sort(names)
    local want = { "checksums.txt", path:match("[^/\\]+$") }
    table.sort(want)
    assert.same(want, names)
  end)

  for what, wrong in pairs({
    ["without the file"] = function()
      return "<html>Please sign in</html>"
    end,
    ["with another sum for it"] = function(name)
      return ("0"):rep(64) .. "  " .. name .. "\n"
    end,
  }) do
    it("asks for the checksums again after a list " .. what, function()
      stub(function(url, dest)
        local name = install.status().binary_path:match("[^/\\]+$")
        put(dest, url:match("checksums%.txt$") and wrong(name) or "mdview-server stand-in")
        return true, { status = 200, status_text = "OK", headers = {}, body = "" }
      end)
      local path, err = install.ensure_binary()
      assert.is_nil(path)
      assert.is_truthy(err:find("checksum", 1, true))
      release("mdview-server stand-in")
      path, err = install.ensure_binary()
      assert.is_nil(err)
      assert.equals(1, fn.filereadable(path))
    end)
  end
end)
