---@module 'mdview.bindings.usrcmds.standalone'
--- Action behind :MDView standalone — hand a file to the relay binary's own
--- watch mode and step out of the way entirely.
---
--- It leaves no Neovim in the chain at all: the relay watches the file on disk
--- itself and broadcasts changes straight to the browser, so the preview
--- outlives `:qa` and can't be taken down by anything happening in the editor.
--- The trade-off is deliberate — it previews the file as SAVED: no
--- unsaved-buffer push, no scroll sync, no cursor marker (nothing that requires
--- knowing where a cursor is). In exchange it costs one small process and keeps
--- running no matter what happens to any editor.
---
--- (An earlier `:MDView detach` kept a headless Neovim in the chain to preserve
--- those live features; it was removed because a detached headless instance is
--- never edited, so live push never actually reached it — it was a static
--- snapshot dominated by this command. See docs/standalone.md.)
---
--- Use it for a reference document you want open beside your work, or to share
--- a rendered doc with something that isn't Neovim.

local detached = require("mdview.adapter.detached")
local install = require("mdview.adapter.install")
local expand_path = require("lib.nvim.cross.fs.expand_path")
local log = require("mdview.helper.log")
local uri = require("mdview.helper.uri")

local notify = require("lib.nvim.notify").create("").notify

local M = {}

--- Probing spawns the relay once. It used to run through vim.fn.system(),
--- which blocked the UI thread for the whole (short, but non-zero) lifetime of
--- that process; vim.system() reports back via callback instead. The verdict is
--- memoised per binary path -- a given binary's flag set does not change while
--- Neovim is running -- so repeated `:MDView standalone` calls probe once.
---@internal
---@type table<string, boolean>
local watch_support_cache = {}

--- The relay's flag listing per binary (from the same probe), so a later flag
--- such as --edit can be checked without a second spawn.
---@internal
---@type table<string, string>
local usage_cache = {}

--- Capability probes whose answer is still out: `M.run` has returned, but the relay is not started yet.
---@internal
---@type integer
local probing = 0

--- How long `M.run_and_wait` waits: the first launch of a binary can take half a minute under an EDR (adapter/prewarm).
local WAIT_MS = 60000

--- Does `bin` understand --watch?
---
--- Worth checking before spawning: standalone mode needs a relay built with
--- watch support (v0.3.0+), but the binary on disk is whatever `install.version`
--- pinned. An older one rejects the flag and exits instantly — and since a
--- detached process has no pipes, that failure is completely silent. Probing
--- turns "nothing happened, no idea why" into an actionable message.
---
--- Go's flag package prints its usage (which lists every defined flag) to
--- stderr and exits non-zero for an unknown flag, so an unknown-flag probe is
--- itself the capability check.
---@internal
---@param bin string
---@param cb fun(supported: boolean)
local function supports_watch(bin, cb)
  local cached = watch_support_cache[bin]
  if cached ~= nil then
    cb(cached)
    return
  end

  local function record(out)
    local supported = type(out) == "string" and out:find("-watch", 1, true) ~= nil
    watch_support_cache[bin] = supported
    usage_cache[bin] = type(out) == "string" and out or ""
    cb(supported)
  end

  if not vim.system then
    record(vim.fn.system({ bin, "--mdview-capability-probe" }))
    return
  end

  probing = probing + 1
  local started, err = pcall(vim.system, { bin, "--mdview-capability-probe" }, { text = true }, function(res)
    -- Go's flag package writes the usage listing to stderr; keep both
    -- streams so the probe works regardless of where it lands.
    local out = (res.stdout or "") .. (res.stderr or "")
    vim.schedule(function()
      probing = probing - 1
      record(out)
    end)
  end)
  if not started then
    probing = probing - 1
    error(err, 0)
  end
end

--- The relay binary to use for standalone mode, in precedence order: an explicit
--- `standalone.binary_path` override, then a build inside this checkout
--- (zero-config — and it's --watch-capable, which the pinned release may not be),
--- then the installed release.
---@internal
---@return string|nil path, string|nil err, mdview.AssetSource|nil source # "dev" override, "local" build, "release"
local function resolve_binary()
  local cfg = require("mdview.config").defaults.standalone or {}
  local server_args = require("mdview.adapter.server_args")
  local override = cfg.binary_path
  if type(override) == "string" and override ~= "" then
    local path = expand_path(override)
    -- spawnable(), not executable(): on Windows an extension-less file passes
    -- the latter and still spawns as ENOENT (see server_args).
    local usable = server_args.spawnable(path)
    if not usable then
      return nil,
        ("standalone.binary_path is not spawnable: %s (looked for %s)"):format(path, server_args.built_binary_name())
    end
    -- The relay is started in the previewed file's folder, where a relative path would name another program than
    -- the one checked here: pass on the absolute one (for a bare name the one found in $PATH).
    local absolute = vim.fn.has("win32") == 1 and vim.fn.fnamemodify(usable, ":p") or vim.fn.exepath(usable)
    return absolute, nil, "dev"
  end
  local built = server_args.local_built_binary()
  if built then
    return built, nil, "local"
  end
  local path, err = install.ensure_binary()
  return path, err, "release"
end

--- Start the relay in standalone watch mode for `file` (default: the current
--- buffer's file).
---   :MDView standalone
---   :MDView standalone notes.md
---   :MDView standalone notes.md --no-browser
---   :MDView standalone notes.md --theme=nvim
---@param file_arg string|nil # path from the route's `file` arg
---@param no_browser boolean|nil # true when --no-browser was passed
---@param theme_arg string|nil # --theme: the look of this preview only
function M.run(file_arg, no_browser, theme_arg)
  if theme_arg and not require("mdview.bindings.usrcmds.theme").is_known(theme_arg) then
    notify(("[mdview] standalone: unknown theme %q"):format(theme_arg), vim.log.levels.ERROR)
    return
  end
  -- The relay reads the file itself, so there is no Lua side that could
  -- translate it. Previewing the original while the config says otherwise
  -- would be a quiet lie; refuse and say how to proceed.
  if require("mdview.core.display").active() then
    notify(
      "[mdview] standalone does not support browser.display_lang / browser.transform: the relay reads the file "
        .. "itself, nothing could translate it. Run `:MDView lang off` (and unset browser.transform) for a "
        .. "standalone preview of the original, or use `:MDView start` for the translated one.",
      vim.log.levels.ERROR
    )
    return
  end
  local target, err = detached.resolve_target(file_arg)
  if not target then
    notify("[mdview] standalone: " .. tostring(err), vim.log.levels.ERROR)
    return
  end

  -- Standalone previews the file as it is *on disk*. Warning here rather than
  -- silently previewing stale content is the correct thing: the user asked for
  -- this file and would otherwise wonder why their edits don't show up.
  --
  -- Any loaded buffer of the file counts, not only the current one. The lookup
  -- compares resolved names, so `target` and a buffer name need not be spelled
  -- the same (backslashes on Windows, /tmp or /var symlinks on macOS).
  local open_buf = require("mdview.core.mirror").loaded_buffer_of(target)
  if open_buf and vim.bo[open_buf].modified then
    notify(
      "[mdview] standalone previews the file on disk — unsaved changes in this buffer won't appear until you :write",
      vim.log.levels.WARN
    )
  end

  local server_args = require("mdview.adapter.server_args")
  local bin, bin_err, bin_source = resolve_binary()
  if not bin then
    notify("[mdview] standalone: " .. tostring(bin_err), vim.log.levels.ERROR)
    return
  end

  -- The capability probe is asynchronous now, so everything that depends on
  -- its verdict moved into this continuation. Nothing else changed about the
  -- ordering: probe first, bail out on an old binary, otherwise carry on.
  supports_watch(bin, function(supported)
    if not supported then
      notify(
        ("[mdview] standalone: this relay binary has no --watch support.\n%s\nIt needs mdview-server v0.3.0+. Either bump install.version, or point standalone.binary_path at a newer/locally built relay."):format(
          bin
        ),
        vim.log.levels.ERROR
      )
      return
    end

    -- The bundle that belongs to the relay: `dev.web_root`, the checkout's `dist/client`, else the release (the same
    -- choice as `:MDView start`); a dev relay with the release bundle is warned about, not silently mixed.
    local web_root, web_err, web_source = server_args.resolve_web_root()
    if not web_root then
      notify("[mdview] standalone: " .. tostring(web_err), vim.log.levels.ERROR)
      return
    end
    server_args.warn_mismatch_once(
      { path = bin, source = bin_source or "release" },
      { path = web_root, source = web_source or "release" }
    )

    local defaults = require("mdview.config").defaults
    local browser_defaults = require("mdview.config.browser").defaults

    -- Generate the token here rather than letting the relay mint its own: a
    -- detached process's stdout goes nowhere, so if the relay chose the token we
    -- could never tell the user the preview URL. That matters for --no-browser,
    -- whose whole point is opening the preview yourself (or from another device).
    local token, token_err = require("mdview.helper.gen_token")()
    if not token then
      notify("[mdview] standalone: " .. tostring(token_err), vim.log.levels.ERROR)
      return
    end
    local port = (defaults.server_port or 43219) + 100
    local theme = require("mdview.core.nvim_theme").url_value(tostring(theme_arg or browser_defaults.theme or "github"))
    local highlighter = tostring(browser_defaults.highlighter or "hljs")

    local args = {
      "--watch",
      target,
      "--token",
      token,
      "--web-root",
      web_root,
      -- Offset well clear of both server_port and the Vite dev server port
      -- (server_port + 1 by default): a standalone preview is meant to sit
      -- alongside a normal session, so it must not compete for the relay's
      -- port, nor land on the Vite dev port during development. The relay's
      -- FindFreePort still walks upward from here if this one is taken.
      "--port",
      tostring(port),
      "--theme",
      theme,
      "--hl",
      highlighter,
    }
    if no_browser then
      args[#args + 1] = "--open=false"
    end
    -- Block editing (edit_blocks): only passed to a relay that lists the flag;
    -- an older one would reject it and exit, silently, since it is detached.
    if defaults.edit_blocks == true then
      if (usage_cache[bin] or ""):find("-edit", 1, true) then
        args[#args + 1] = "--edit"
      else
        notify(
          "[mdview] standalone: this relay binary has no --edit support; block editing is off for this preview.",
          vim.log.levels.WARN
        )
      end
    end

    local pid, spawn_err = detached.spawn(bin, args, vim.fn.fnamemodify(target, ":h"))
    if not pid then
      notify("[mdview] standalone: failed to spawn relay: " .. tostring(spawn_err), vim.log.levels.ERROR)
      return
    end

    local url = ("http://localhost:%d/?key=%s&token=%s&theme=%s&hl=%s"):format(
      port,
      require("mdview.helper.normalize").path_for_url(target),
      uri.encode(token),
      uri.encode(theme),
      uri.encode(highlighter)
    )

    log.debug(("standalone: spawned pid %d for %s at %s"):format(pid, target, url), nil, "usercmds.standalone", true)

    local msg = ("[mdview] standalone preview started (pid %d) for %s\nNo Neovim involved — it follows the file on disk. Stop it by killing the pid."):format(
      pid,
      vim.fn.fnamemodify(target, ":t")
    )
    if no_browser then
      -- Nothing opened a tab, so the URL is the only way in. Port is the
      -- requested one; the relay walks upward if it was taken.
      msg = msg .. ("\nOpen: %s\n(if port %d was taken, the relay picked the next free one)"):format(url, port)
    end
    notify(msg, vim.log.levels.INFO)
  end)
end

--- `M.run`, back only when the relay is started or the reason why not was reported. For a Neovim that quits right after
--- (scripts/mdview-bg.*): the capability probe answers through the event loop, which a `qa!` would not get to.
---@param file_arg string|nil
---@param no_browser boolean|nil
---@return nil
function M.run_and_wait(file_arg, no_browser)
  M.run(file_arg, no_browser)
  vim.wait(WAIT_MS, function()
    return probing == 0
  end, 10)
end

return M
