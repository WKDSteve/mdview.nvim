# Installation

## Requirements

| | Needed for | Notes |
|---|---|---|
| Neovim 0.11+ | everything | |
| [`lib.nvim`](https://github.com/WKDSteve/lib.nvim) | everything | declare it as a dependency, see below |
| `curl` | first `:MDView start` | downloads the relay binary + client bundle from GitHub Releases |
| `tar` | first `:MDView start` | extracts the client bundle (ships with Windows 10+, macOS, Linux) |
| a browser | viewing the preview | |

No Go, Rust or Node toolchain is needed to *run* mdview — that is only for
[building from source](development.md).

Two more plugins are detected at runtime and integrate if present, never
required: see [companion-plugins.md](companion-plugins.md).

Declared tools (currently just `curl`) live in [install.json](install.json)
and are read by lib.nvim's
[deps module](https://github.com/WKDSteve/lib.nvim/blob/main/lua/lib/nvim/deps/README.md),
which can show a one-time popup listing them and why they're needed, on the
first `setup()` call after installing. The popup is opt-in: set
`vim.g.lib_nvim_deps_first_run = true` to get it. `:Lib deps show mdview.nvim`
shows the same report at any time. With the popup switched on, turn it off for
this plugin with `deps_popup = false` in `setup()` (see
[configuration.md](configuration.md)).

## How the runtime pieces get there

`:MDView start` spawns a native relay binary and serves a prebuilt browser
client (HTML/JS/WASM) from a directory. Neither is committed to the repository,
so cloning the plugin alone does not produce them. On the first `:MDView start`
for a given `install.version`, mdview downloads and checksum-verifies both from
GitHub Releases into `stdpath("data")/mdview/bin/<version>/` and reuses them
from then on. Check what is present with `:checkhealth mdview`.

**Downloading only on request.** `vim.g.lib_binaries = "manual"` (a setting of
[`lib.nvim.binaries`](https://github.com/WKDSteve/lib.nvim/blob/main/lua/lib/nvim/binaries/README.md), shared by all
plugins that download binaries) stops mdview from downloading anything on its own: `:MDView start` then reports that
the binaries are on request only. `require("lib.nvim.binaries").fetch("mdview.nvim")` downloads them (a user command
of your configuration can call it); `"never"` forbids even that. The default is `"auto"`, the behaviour above. To
download at install time instead of on the first start, use a `build` hook of your plugin manager
([lazy.nvim](#lazynvim)).

## Features and the release they need

A plugin manager updates the Lua code, while relay and browser client come from
the release `install.version` names. The plugin pins a release that has what it
offers; if you pin an older one yourself (or run a commit that is ahead of the
last release), these are missing. `:checkhealth mdview` lists them for your
setup.

| Feature | Since | With an older release |
|---|---|---|
| :MDView edit (block editing) | v0.4.4 | a warning; clicks in the preview do not edit |
| :MDView source (Markdown source view) | v0.4.7 | a warning; the page stays rendered |
| :MDView images and the image lightbox | v0.4.7 | a warning; images stay as they are |
| :MDView clickcursor (a click moves the cursor) | v0.4.7 | a warning; a click does nothing |
| a linked document in a tab of its own | v0.4.7 | a warning with `browser.link_click = "new_tab"` |
| ```mermaid blocks as diagrams | v0.4.9 | nothing: the block stays code |
| :MDView tabbar (a bar of the Neovim tabs in the preview) | v0.4.11 | a warning; no bar appears |
| :MDView bufferbar (a bar of the Neovim buffers in the preview) | v0.4.12 | a warning; no bar appears |
| :MDView groupbar (a bar of the Neovim tabs with their buffers) | v0.4.12 | a warning; no bar appears |
| a new Neovim buffer from the preview (Copy menu) | v0.4.12 | nothing: the Copy menu has no such item |
| a new Neovim buffer in the current window, or in a new tab (Copy menu) | v0.4.13 | the one item opens the buffer in the current window |
| closing a buffer from the buffer and group bars (×) | v0.4.13 | nothing: the bars have no × |
| the buffer and group bars with many buffers (control messages over 1 KiB) | v0.4.14 | from about 5 buffers (11 with the buffer bar alone) the bars stop updating |
| Open… in the buffer and group bars (a file of the cwd) | v0.4.14 | nothing: the bars have no Open… |
| moving a buffer in the buffer and group bars | v0.4.14 | nothing: a buffer cannot be dragged |
| a buffer moved in the group bar moves in the tabline order (vim.t.bufs) of its tab | v0.4.16 | a warning with a tabline order; a buffer moved in another tab's group moves in the current tab's tabline order |
| the explorer and case icons of the group bar (another folder, browser.case_dir) | v0.4.15 | a warning with `browser.case_dir` set; the group bar ends in Open… of the cwd |
| a click in the file dialog shows the file, Shift+click opens it in the background, Ctrl+click keeps the dialog | v0.4.20 | nothing: Shift+click does what Ctrl+click does, the file is shown |
| closing an open file from the file dialog (×) | v0.4.20 | nothing: the dialog has no × |
| the buttons for Neovim's cwd and the folder of the document in the file dialog | v0.4.20 | nothing: the dialog has no such buttons |
| a color strip for open files that belong together (browser.buffer_colors, register_buffer_group) | v0.4.21 | a warning with `browser.buffer_colors` set; the bars and the dialog look as before |
| the controls around the preview (browser.controls) | v0.4.22 | a warning; the preview stays plain |
| a new theme without a new tab, and the settings for the page | v0.4.22 | nothing: `:MDView theme` opens the preview anew |
| a control sent while a tab opens reaches it once (the relay says which tabs got it) | v0.4.16 | nothing: what was sent while the tab opened is sent again; now and then a toggle sent then (`:MDView source toggle`) is undone |
| a Neovim colorscheme as preview theme | v0.4.9 | a warning with `browser.theme = "nvim…"`; the GitHub style |
| :MDView overlay magnifier (focus zoom) | v0.4.9 | a warning; nothing is enlarged |
| reusing the tab of an ended session | v0.4.8 | nothing: a new tab opens |
| a picture buffer shown as the picture | v0.4.18 | nothing: the preview stays on the document before (also on a shared relay, until every Neovim on it is stopped and started again) |
| one poll request per tick (GET /events) | v0.4.7 | nothing: one request per queue |
| GET /events held back until the browser has something (fewer requests, a click arrives at once) | the release after v0.4.21 | nothing: the plugin asks every `inbound_poll_ms`, as before |

To update: update the plugin with your plugin manager (that raises the pinned
release), remove an `install = { version = ... }` override if you set one, then
`:MDView stop` and `:MDView start`. The new release is downloaded on that start;
with `vim.g.lib_binaries = "manual"` fetch it first with
`:lua require("lib.nvim.binaries").fetch("mdview.nvim")`.

There is no channel for unreleased builds of `main`.

## Installation variants

| Variant | You need | `setup()` | Use when |
|---|---|---|---|
| **A — Release (recommended)** | nothing but `curl`/`tar` | no `dev`/`standalone` keys | normal use, including a local clone you only edit Lua in (with no build inside it: one is used ahead of the release) |
| **B — locally built relay** | Go 1.26.4+ | `dev.binary_path` (+ `standalone.binary_path`) | you changed Go code, or need relay features newer than the pinned release |
| **C — full source build** | Go + Rust + `wasm-pack` + Node 18+ | `dev.binary_path` **and** `dev.web_root` | you changed the client (TS) or the WASM renderer (Rust) |

Variants B and C are described step by step in
[Development](development.md#build-variants). Two traps worth knowing before
you set them:

- A usable `dev.binary_path`/`dev.web_root` takes that piece from your path
  instead of the release. A path that does not exist is only warned about
  (`dev.binary_path is not spawnable, ignoring it: ...`): `:MDView start` then
  falls back to a build inside the checkout, else to the release.
- On Windows, `npm run build:go` produces `native/server/mdview-server.exe`.
  It wrote that name without the suffix until 2026-08-30, and Windows cannot
  spawn an extension-less binary at all — so a checkout from before then needs
  one rebuild. Naming the extension-less path in `binary_path` still works; the
  resolver looks for the `.exe` beside it.

### When to use which loading strategy

| Variant | Startup impact | Commands available | When to use |
|---|---|---|---|
| **`ft`/`cmd` (Recommended)** | Minimal | On `:MDView` or when opening a markdown file | Default — true lazy-loading |
| **`lazy = false`** | Loads immediately | Right from the start | Only if you want the plugin fully initialized before any command |

## lazy.nvim

`version = "*"` loads the newest release tag; without that line lazy.nvim loads the `main` branch.

*Lazy-load on markdown files or the plugin's own commands (recommended):*
```lua
{
  "WKDSteve/mdview.nvim",
  version = "*",
  dependencies = { "WKDSteve/lib.nvim" },
  ft = { "markdown" },
  cmd = { "MDView" },
  config = function()
    require("mdview").setup()
  end,
}
```

*Download relay and client when the plugin is installed or updated (optional):*
without it the download happens on the first `:MDView start` of a release, which then waits a few seconds. A
`build` hook does it right away, also after an update that raises the pinned release:
```lua
{
  "WKDSteve/mdview.nvim",
  version = "*",
  dependencies = { "WKDSteve/lib.nvim" },
  ft = { "markdown" },
  cmd = { "MDView" },
  build = function()
    require("mdview.adapter.install") -- registers mdview's download with lib.nvim.binaries
    local res = require("lib.nvim.binaries").fetch("mdview.nvim")["mdview.nvim"]
    if not (res and res.ok) then
      error(res and res.err or "mdview.nvim: download failed")
    end
  end,
  config = function()
    require("mdview").setup()
  end,
}
```
The hook downloads the release `install.version` names (the plugin's pin unless you set one). It is a request
in the sense of `vim.g.lib_binaries`: with `"manual"` it downloads, with `"never"` it fails with that message (leave
`build` out then). With `dev.binary_path`/`dev.web_root` set it is not needed. Run it again by hand with
`:Lazy build mdview.nvim`.

*Load at startup (eager):*
```lua
{
  "WKDSteve/mdview.nvim",
  version = "*",
  dependencies = { "WKDSteve/lib.nvim" },
  lazy = false,
  config = function()
    require("mdview").setup()
  end,
}
```

## packer

```lua
use {
  "WKDSteve/mdview.nvim",
  requires = { "WKDSteve/lib.nvim" },
  ft = { "markdown" },
  cmd = { "MDView" },
  config = function()
    require("mdview").setup()
  end,
}
```

## Verifying the installation

```vim
:checkhealth mdview
```

Reports whether `curl` is available, whether the relay binary and client bundle
for the pinned `install.version` are cached, and where. Then open a markdown
file and run `:MDView start`.

No external toolchain is required to run the plugin — see [Development](development.md) only if you want to build mdview.nvim itself from source.
