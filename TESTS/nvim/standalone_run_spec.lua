---@module 'tests.nvim.standalone_run_spec'
-- The whole run of :MDView standalone (mdview.bindings.usrcmds.standalone.run): which relay binary and
-- bundle it takes, the capability probe, the arguments the detached relay is started with, and what the user
-- is told. vim.system (the probe), the spawn and the binary/bundle lookups are stubbed -- no process starts.
-- The helpers resolve_web_root / warn_mismatch_once have their own cases in server_args_spec.lua.

---@diagnostic disable: undefined-global

local standalone = require("mdview.bindings.usrcmds.standalone")
local detached = require("mdview.adapter.detached")
local server_args = require("mdview.adapter.server_args")
local display = require("mdview.core.display")
local config = require("mdview.config")

local TARGET = "/work/notes/notes.md"
local USAGE_WATCH = "Usage:\n  -watch string\n  -token string\n"
local USAGE_WATCH_EDIT = USAGE_WATCH .. "  -edit\n"

local saved, spawned, probes, messages, usage_for_probe
local binary_n = 0

---@return string # a binary path no earlier case used (the probe verdict is memoised per path)
local function fresh_binary()
  binary_n = binary_n + 1
  return ("/fake/relay-%d/mdview-server"):format(binary_n)
end

---Replace tbl[key] for one case; after_each puts the original back.
local function stub(tbl, key, value)
  saved[#saved + 1] = { tbl, key, tbl[key] }
  tbl[key] = value
end

local function messages_matching(level, needle)
  for _, m in ipairs(messages) do
    if (level == nil or m.level == level) and m.msg:find(needle, 1, true) then
      return true
    end
  end
  return false
end

--- Run `standalone.run` and wait until it either spawned or reported.
local function run(file, no_browser)
  standalone.run(file, no_browser)
  vim.wait(1000, function()
    return #spawned > 0 or #messages > 0
  end, 10)
end

before_each(function()
  saved, spawned, probes, messages = {}, {}, {}, {}
  usage_for_probe = USAGE_WATCH

  stub(vim, "notify", function(msg, level)
    messages[#messages + 1] = { msg = tostring(msg), level = level }
  end)
  stub(display, "active", function()
    return false
  end)
  stub(detached, "resolve_target", function()
    return TARGET
  end)
  stub(detached, "spawn", function(bin, args, cwd)
    spawned[#spawned + 1] = { bin = bin, args = args, cwd = cwd }
    return 4242
  end)
  local bin = fresh_binary()
  stub(server_args, "local_built_binary", function()
    return bin
  end)
  stub(server_args, "resolve_web_root", function()
    return "/fake/web", nil, "local"
  end)
  stub(server_args, "warn_mismatch_once", function() end)
  stub(vim, "system", function(cmd, _, on_exit)
    probes[#probes + 1] = cmd
    on_exit({ code = 2, stdout = "", stderr = usage_for_probe })
  end)

  local defaults = config.defaults
  stub(defaults, "server_port", 43219)
  stub(defaults, "edit_blocks", false)
  stub(defaults, "standalone", {})
end)

after_each(function()
  for i = #saved, 1, -1 do
    local tbl, key, old = unpack(saved[i])
    tbl[key] = old
  end
end)

describe("standalone.run", function()
  it("probes the binary, then starts it detached in the file's folder with --watch and a port offset by 100", function()
    run(nil, false)
    assert.are.equal(1, #probes)
    assert.are.equal("--mdview-capability-probe", probes[1][2])
    assert.are.equal(1, #spawned)
    local a = spawned[1].args
    assert.are.equal("--watch", a[1])
    assert.are.equal(TARGET, a[2])
    assert.are.equal("--token", a[3])
    assert.is_truthy(a[4] and #a[4] > 0)
    assert.are.same(
      { "--web-root", "/fake/web", "--port", "43319", "--theme", "github", "--hl", "hljs" },
      { unpack(a, 5, 12) }
    )
    assert.are.equal(12, #a) -- no --open=false, no --edit
    assert.are.equal("/work/notes", spawned[1].cwd)
    assert.is_true(messages_matching(vim.log.levels.INFO, "standalone preview started (pid 4242)"))
  end)

  it("--no-browser passes --open=false and prints the URL, the only way into the preview", function()
    run(nil, true)
    local a = spawned[1].args
    assert.are.equal("--open=false", a[#a])
    assert.is_true(messages_matching(vim.log.levels.INFO, "http://localhost:43319/?key="))
    assert.is_true(messages_matching(vim.log.levels.INFO, "&token="))
  end)

  it("--theme decides the look of this preview only, an unknown one starts nothing", function()
    standalone.run(nil, false, "catppuccin-light")
    vim.wait(1000, function()
      return #spawned > 0
    end, 10)
    local a = spawned[1].args
    assert.are.same({ "--theme", "catppuccin-light" }, { a[9], a[10] })
    standalone.run(nil, false, "nope")
    assert.are.equal(1, #spawned)
    assert.is_true(messages_matching(vim.log.levels.ERROR, "unknown theme"))
  end)

  it("a relay without --watch is refused with the version hint, nothing is spawned", function()
    usage_for_probe = "Usage:\n  -port int\n"
    run(nil, false)
    assert.are.equal(0, #spawned)
    assert.is_true(messages_matching(vim.log.levels.ERROR, "no --watch support"))
  end)

  it("edit_blocks passes --edit to a relay that lists the flag", function()
    config.defaults.edit_blocks = true
    usage_for_probe = USAGE_WATCH_EDIT
    run(nil, false)
    local a = spawned[1].args
    assert.are.equal("--edit", a[#a])
  end)

  it("edit_blocks with a relay that lacks --edit warns and starts without it", function()
    config.defaults.edit_blocks = true
    run(nil, false)
    assert.are.equal(1, #spawned)
    assert.are.equal(12, #spawned[1].args)
    assert.is_true(messages_matching(vim.log.levels.WARN, "no --edit support"))
  end)

  it("refuses when a display language or transform is active, before probing anything", function()
    display.active = function()
      return true
    end
    run(nil, false)
    assert.are.equal(0, #probes)
    assert.are.equal(0, #spawned)
    assert.is_true(messages_matching(vim.log.levels.ERROR, "display_lang"))
  end)

  it("reports a target it cannot resolve", function()
    detached.resolve_target = function()
      return nil, "no file"
    end
    run(nil, false)
    assert.are.equal(0, #spawned)
    assert.is_true(messages_matching(vim.log.levels.ERROR, "standalone: no file"))
  end)

  it("reports a missing bundle instead of starting a relay that cannot serve", function()
    server_args.resolve_web_root = function()
      return nil, "no bundle found"
    end
    run(nil, false)
    assert.are.equal(0, #spawned)
    assert.is_true(messages_matching(vim.log.levels.ERROR, "no bundle found"))
  end)

  it("an unusable standalone.binary_path is an error naming the path", function()
    config.defaults.standalone = { binary_path = "/nope/relay" }
    stub(server_args, "spawnable", function()
      return nil
    end)
    run(nil, false)
    assert.are.equal(0, #spawned)
    assert.is_true(messages_matching(vim.log.levels.ERROR, "standalone.binary_path is not spawnable"))
  end)

  describe("standalone.binary_path on disk", function()
    local windows = vim.fn.has("win32") == 1
    local exe = windows and "relay.exe" or "relay"
    local root, cwd, env

    ---@param dir string
    ---@return string # an executable file in `dir`
    local function relay_in(dir)
      vim.fn.mkdir(dir, "p")
      local path = dir .. "/" .. exe
      assert(io.open(path, "w")):close()
      vim.uv.fs_chmod(path, 493) -- 0755
      return path
    end

    ---@param binary_path string
    ---@return string|nil # what is started, with forward slashes
    local function started(binary_path)
      spawned, messages = {}, {}
      config.defaults.standalone = { binary_path = binary_path }
      run(nil, false)
      return spawned[1] and (spawned[1].bin:gsub("\\", "/")) or nil
    end

    before_each(function()
      cwd = vim.fn.getcwd()
      env = { HOME = vim.env.HOME, PATH = vim.env.PATH }
      root = vim.fn.tempname()
      vim.fn.mkdir(root, "p")
      root = vim.fs.normalize(assert(vim.uv.fs_realpath(root)))
      vim.api.nvim_set_current_dir(root)
    end)

    after_each(function()
      vim.env.HOME, vim.env.PATH = env.HOME, env.PATH
      vim.env.MDVIEW_SPEC_DIR, vim.env.MDVIEW_SPEC_BASE = nil, nil
      vim.api.nvim_set_current_dir(cwd)
      vim.fn.delete(root, "rf")
    end)

    it("`~` and variables are resolved once, the rest is a name", function()
      vim.env.MDVIEW_SPEC_DIR = "elsewhere"
      relay_in(root .. "/1/a1") -- what `a[1]` would be as a pattern
      for i, name in ipairs({ "a[1]", "with space", "ü", "$MDVIEW_SPEC_DIR", "`mkdir marker`", "50%", "#1" }) do
        local base = root .. "/" .. i .. "/" .. name
        local relay = relay_in(base)
        -- the variable holds the name: what comes out of it is not expanded again
        vim.env.MDVIEW_SPEC_BASE = base
        assert.are.equal(relay, started("$MDVIEW_SPEC_BASE/" .. exe))
        if not name:find("$", 1, true) then
          assert.are.equal(relay, started(relay))
        end
      end
      if not windows then -- the home folder is no matter of $HOME there
        vim.env.HOME = root
        local relay = relay_in(root .. "/at-home")
        assert.are.equal(relay, started("~/at-home/" .. exe))
      end
      assert.is_nil(vim.uv.fs_stat(root .. "/marker"), "nothing of a name is run")
    end)

    it("a relative path is the file below the working directory, also for the relay started elsewhere", function()
      local relay = relay_in(root .. "/bin")
      assert.are.equal(relay, started("bin/" .. exe))
      assert.are.equal(relay, (vim.fs.normalize(started("./bin/" .. exe)):gsub("/%./", "/")))
    end)

    it("a bare name is the program found in $PATH", function()
      if windows then
        pending("n/a on Windows: only files are looked at there, not $PATH")
        return
      end
      local relay = relay_in(root .. "/in-path")
      vim.env.PATH = root .. "/in-path:" .. env.PATH
      assert.are.equal(relay, started(exe))
    end)

    it("an empty path is no override, a missing file or a folder is an error without a fallback", function()
      local built = server_args.local_built_binary()
      assert.are.equal(built, started(""))
      vim.fn.mkdir(root .. "/folder.d", "p")
      for _, path in ipairs({
        root .. "/missing/" .. exe,
        "missing/" .. exe,
        "$MDVIEW_SPEC_BASE/" .. exe,
        root .. "/folder.d",
      }) do
        assert.is_nil(started(path))
        assert.is_true(messages_matching(vim.log.levels.ERROR, "standalone.binary_path is not spawnable: " .. path))
      end
    end)
  end)

  it("a spawn failure is reported", function()
    detached.spawn = function()
      return nil, "ENOENT"
    end
    run(nil, false)
    assert.is_true(messages_matching(vim.log.levels.ERROR, "failed to spawn relay: ENOENT"))
  end)
end)
