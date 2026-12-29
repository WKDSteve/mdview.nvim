---@module 'mdview.adapter.install'
-- Ensures the platform-matching mdview-server binary and the prebuilt
-- browser client bundle (HTML/JS/WASM) are present locally, downloading and
-- checksum-verifying both from GitHub Releases on first use for this
-- version — same bootstrap pattern as mason.nvim/nvim-treesitter. No Go or
-- Rust toolchain is required on the end user's machine.

local fn = vim.fn
local log = require("mdview.helper.log")
local is_windows = require("mdview.helper.is_windows")

local M = {}

local CLIENT_ASSET = "mdview-client.tar.gz"

-- Read through to mdview.config.defaults.install so a fork or a pinned
-- release version (require('mdview').setup({ install = {...} })) is honored.
---@internal
---@return string repo, string version
local function install_source()
  local install_cfg = require("mdview.config").defaults.install
  return install_cfg.repo, install_cfg.version
end

---@internal
---@return string os_name, string arch
local function platform_triplet()
  local os_name
  if is_windows() then
    os_name = "windows"
  elseif fn.has("mac") == 1 then
    os_name = "darwin"
  else
    os_name = "linux"
  end

  local arch = "amd64"
  local uv = vim.uv or vim.loop
  local uname = uv and uv.os_uname and uv.os_uname()
  if uname and uname.machine then
    local m = uname.machine:lower()
    if m:match("arm64") or m:match("aarch64") then
      arch = "arm64"
    end
  end

  return os_name, arch
end

---@internal
---@return string
local function binary_name()
  local os_name, arch = platform_triplet()
  local ext = is_windows() and ".exe" or ""
  return string.format("mdview-server_%s_%s%s", os_name, arch, ext)
end

---@internal
---@return string
local function install_dir()
  local _, version = install_source()
  return fn.stdpath("data") .. "/mdview/bin/" .. version
end

-- Compute sha256 of a file's raw bytes.
---@internal
---@param path string
---@return string|nil
local function file_sha256(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local content = f:read("*a")
  f:close()
  if not content then
    return nil
  end
  return require("mdview.helper.sha256").hex(content)
end

-- Parse a goreleaser-style checksums.txt (lines: "<sha256>  <filename>") and
-- return the expected checksum for `name`, or nil if not listed.
---@internal
---@param checksums_text string
---@param name string
---@return string|nil
local function expected_checksum(checksums_text, name)
  for line in checksums_text:gmatch("[^\r\n]+") do
    local sum, fname = line:match("^(%x+)%s+%*?(.+)$")
    if sum and fname == name then
      return sum:lower()
    end
  end
  return nil
end

-- 60s/100MB: generous for a Go binary or a small client tarball over a slow
-- connection, but bounded -- a hung or malicious server must not block this
-- (synchronous, main-loop-blocking) call forever or fill the disk (SEC-21).
local DOWNLOAD_TIMEOUT_S = 60
local DOWNLOAD_MAX_BYTES = 100 * 1024 * 1024

---@internal
---One download through lib.nvim.net.curl (`download_blocking`: timeout and size bounded, a failed or
---oversize transfer removes its partial file). GitHub release assets answer with a redirect, so `-L`
---is passed on; curl exits 0 for an HTTP 404 and writes the error page to `dest`, so the status is
---checked here and the file removed.
---@param url string
---@param dest string
---@return boolean ok, string|nil err
local function curl_download(url, dest)
  if fn.executable("curl") ~= 1 then
    return false, "curl not found in PATH; cannot download mdview release assets"
  end
  local ok, resp = require("lib.nvim.net.curl").download_blocking(url, dest, {
    timeout_ms = DOWNLOAD_TIMEOUT_S * 1000,
    max_bytes = DOWNLOAD_MAX_BYTES,
    raw_args = { "-L" },
  })
  if not ok then
    pcall(os.remove, dest)
    return false, ("download failed for %s: %s"):format(url, vim.trim(tostring(resp)))
  end
  if resp.status < 200 or resp.status >= 300 then
    pcall(os.remove, dest)
    return false, ("download failed for %s: HTTP %d"):format(url, resp.status)
  end
  return true, nil
end

-- Where a download goes until it is complete (and, for an asset, verified). A
-- readable dir/name counts as installed and trusted from the next call on, so it
-- only ever appears by a rename: a Neovim that ends mid-transfer leaves this file.
---@internal
---@param path string
---@return string
local function part_path(path)
  return ("%s.part%d"):format(path, fn.getpid())
end

---@internal
---@param part string
---@param path string
---@return boolean ok, string|nil err
local function put_in_place(part, path)
  local ok, err = (vim.uv or vim.loop).fs_rename(part, path)
  if ok then
    return true, nil
  end
  pcall(os.remove, part)
  return false, ("could not write %s: %s"):format(path, tostring(err))
end

-- Download `name` from the configured release into dir/name (skipped if it
-- already exists) and verify it against dir/checksums.txt.
---@internal
---@param dir string
---@param name string
---@return string|nil path, string|nil err
local function ensure_asset(dir, name)
  local path = dir .. "/" .. name
  if fn.filereadable(path) == 1 then
    return path, nil
  end

  -- vim.g.lib_binaries = "manual" | "never": nothing is downloaded unasked (lib.nvim.binaries)
  -- A lib.nvim without the module (older checkout) means "auto", as before.
  local has_binaries, binaries = pcall(require, "lib.nvim.binaries")
  if has_binaries then
    local allowed, why = binaries.guard("mdview.nvim")
    if not allowed then
      return nil, why
    end
  end

  local mkdir_ok = pcall(fn.mkdir, dir, "p")
  if not mkdir_ok then
    return nil, "failed to create install directory: " .. dir
  end

  local repo, version = install_source()
  local base_url = ("https://github.com/%s/releases/download/%s"):format(repo, version)
  local checksums_path = dir .. "/checksums.txt"
  if fn.filereadable(checksums_path) == 0 then
    local checksums_part = part_path(checksums_path)
    local ok, err = curl_download(base_url .. "/checksums.txt", checksums_part)
    if ok then
      ok, err = put_in_place(checksums_part, checksums_path)
    end
    if not ok then
      return nil, err
    end
  end

  local part = part_path(path)
  local dl_ok, dl_err = curl_download(base_url .. "/" .. name, part)
  if not dl_ok then
    return nil, dl_err
  end

  local cf = io.open(checksums_path, "r")
  if not cf then
    pcall(os.remove, part)
    return nil, "failed to read downloaded checksums.txt"
  end
  local checksums_text = cf:read("*a")
  cf:close()

  local expected = expected_checksum(checksums_text, name)
  -- A list that does not fit goes too: it may be the wrong one (a proxy's or a
  -- login page served with a 200), and kept it would fail every later try.
  if not expected then
    pcall(os.remove, part)
    pcall(os.remove, checksums_path)
    return nil, "no checksum entry found for " .. name .. " in checksums.txt"
  end

  local actual = file_sha256(part)
  if not actual or actual:lower() ~= expected then
    pcall(os.remove, part)
    pcall(os.remove, checksums_path)
    return nil, ("checksum mismatch for %s: expected %s, got %s"):format(name, expected, tostring(actual))
  end

  local placed, place_err = put_in_place(part, path)
  if not placed then
    return nil, place_err
  end

  log.debug("verified and installed " .. name, nil, "install", true)
  return path, nil
end

-- Unpack dir/archive into dir/target. tar runs inside `dir` and sees only
-- relative names: GNU tar (Git Bash puts it ahead of Windows' own) reads the
-- colon of "C:/..." as a remote host.
---@internal
---@param dir string
---@param archive string
---@param target string
---@return boolean ok
local function extract_archive(dir, archive, target)
  local argv = require("mdview.utils.start_argv")({ "tar", "-xzf", archive, "-C", target })
  local started, job = pcall(fn.jobstart, argv, { cwd = dir }) ---@type boolean, any
  if not started or job <= 0 then
    return false
  end
  local code = fn.jobwait({ job }, DOWNLOAD_TIMEOUT_S * 1000)[1]
  if code == -1 then
    require("mdview.helper.stop_job")(job)
    -- wait for the end: a tar that still writes would refill the directory the caller removes
    fn.jobwait({ job }, 5000)
  end
  return code == 0
end

-- Report whether the platform binary / client bundle for the currently
-- configured install version are already installed, without downloading or
-- verifying anything. Read-only — safe to call from :checkhealth.
---@return { binary_installed: boolean, binary_path: string, client_installed: boolean, client_dir: string }
function M.status()
  local dir = install_dir()
  local bin_path = dir .. "/" .. binary_name()
  local client_dir = dir .. "/client"
  return {
    binary_installed = fn.filereadable(bin_path) == 1,
    binary_path = bin_path,
    client_installed = fn.isdirectory(client_dir) == 1,
    client_dir = client_dir,
  }
end

-- Ensure the platform-matching mdview-server binary is present and
-- checksum-verified. Returns its absolute path.
---@return string|nil path, string|nil err
function M.ensure_binary()
  local dir = install_dir()
  local name = binary_name()

  local path, err = ensure_asset(dir, name)
  if not path then
    return nil, err
  end

  if not is_windows() then
    fn.system({ "chmod", "+x", path })
  end

  return path, nil
end

-- Ensure the prebuilt browser client bundle (HTML/JS/WASM) is present,
-- checksum-verified, and extracted. Returns the directory to pass to the
-- server as --web-root.
---@return string|nil web_root, string|nil err
function M.ensure_client_bundle()
  local dir = install_dir()
  local extracted_dir = dir .. "/client"

  if fn.isdirectory(extracted_dir) == 1 then
    return extracted_dir, nil
  end

  local archive_path, err = ensure_asset(dir, CLIENT_ASSET)
  if not archive_path then
    return nil, err
  end

  local mkdir_ok = pcall(fn.mkdir, extracted_dir, "p")
  if not mkdir_ok then
    return nil, "failed to create client bundle directory: " .. extracted_dir
  end

  if not extract_archive(dir, CLIENT_ASSET, "client") then
    -- A failed/partial extract (missing tar, disk full, truncated archive)
    -- leaves extracted_dir on disk, empty or half-populated. The isdirectory
    -- check above would accept it as a finished bundle on the next call, the
    -- same failure mode curl_download's own cleanup exists to avoid.
    fn.delete(extracted_dir, "rf")
    return nil, "failed to extract " .. CLIENT_ASSET
  end

  return extracted_dir, nil
end

-- Download server and client bundle on request (`lib.nvim.binaries.fetch("mdview.nvim")`, which lifts a
-- `vim.g.lib_binaries = "manual"` for the call).
local has_binaries, binaries = pcall(require, "lib.nvim.binaries")
if has_binaries then
  binaries.register("mdview.nvim", {
    fetch = function()
      local _, bin_err = M.ensure_binary()
      if bin_err then
        return false, bin_err
      end
      local _, client_err = M.ensure_client_bundle()
      if client_err then
        return false, client_err
      end
      return true
    end,
    status = function()
      local s = M.status()
      return ("server %s, client bundle %s"):format(
        s.binary_installed and "installed" or "missing",
        s.client_installed and "installed" or "missing"
      )
    end,
  })
end

return M
