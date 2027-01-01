# mdview.nvim — Commands, Autocommands & Keymaps

## User commands

mdview.nvim registers a single `:MDView <subcommand>` command (built via
[`lib.nvim.bindings.usercmd.composer`](https://github.com/WKDSteve/lib.nvim)), with
`<Tab>` completion for every subcommand and typed argument below.

| Command | Args | Description |
| --- | --- | --- |
| `:MDView start [file] [cwd=...] [port=N]` | optional file path, `cwd=...` and/or `port=N` override, any order, `complete=file` | Spawns the mdview-server relay (downloading it on first use), attaches buffer-change autocommands, and opens the browser preview. If `file` is given, that file is targeted instead of the current buffer; its first content is the text of the buffer that has it loaded (unsaved edits included) or, when no buffer has it loaded (never opened, or opened but unloaded, as with `nvim a.md b.md` or `:bunload`), the file on disk — never an empty document. It is loaded into a listed buffer without a window, also while a session runs. A file that does not exist or is not previewable is reported before anything is started. `cwd=...` overrides `mdview.config.defaults.server_cwd` for this spawn only (ignored if a server is already running). `port=N` does the same for `server_port` — for a firewall rule or a port-forward that has to match exactly, on one machine, without editing the config everyone else shares. Restored after the spawn, so the next plain `:MDView start` does not silently inherit it; out of range (1–65535) is refused, and it is ignored with a warning when a server is already running. |
| `:MDView stop` | none | Stops the relay process, detaches autocommands and shuts down the session. The preview tab is told: it waits for the next start (`browser.reuse_orphan_tab`, default) or closes itself. With `browser.browser_autoclose` the browser process mdview started is ended too (isolated mode). |
| `:MDView toggle [file] [cwd=...]` | same as `:MDView start`, `complete=file` | Starts the preview if no session is running, otherwise stops it. Thin dispatcher over `:MDView start`/`:MDView stop`; start-style args are forwarded when starting, ignored when stopping. |
| `:MDView open` | none | Re-opens a browser tab for the current buffer against the **already-running** session (does not start a new server — requires `:MDView start` first). Pushes the current buffer's content so the new tab isn't empty, then opens the browser via the same key/token URL logic `:MDView start` uses. Fails loudly with `vim.notify` if no session is running. |
| `:MDView theme [name]` | optional theme name, `complete` over known themes | Switches the preview theme at runtime (`github` \| `dark-dimmed` \| `plain` \| `tokyonight` \| `catppuccin`, optionally `-light`/`-dark`, or `nvim` / `nvim:<colorscheme>`). Sets `browser.theme`; the open tab changes its look at once, and the preview is opened anew only when no tab is left; no argument reports the current theme. |
| `:MDView weblogs` | none | Opens a scratch buffer showing the relay server's stdout/stderr log, including `[client]` browser-side diagnostics POSTed back to the relay. |
| `:MDView log [level]` | optional level filter (`trace`\|`debug`\|`info`\|`warn`\|`error`) | Shows mdview's own internal structured log ring (launcher/live-push/ws_client/…) in a scratch buffer — distinct from the relay's stdout. Filters to that level and above. |
| `:MDView log export [path]` | optional output path, `complete=file` | Writes the internal log ring to a file (default: `stdpath('log')/mdview-log.txt`). Asks before it replaces a file at `[path]`; with `:MDView!` it does not. |
| `:MDView file-log` | none | Toggles **persistent file logging** of the relay's stdout, then reports the state. Opt-in and off by default (`file_log`), so a plain `:MDView start` writes nothing to disk. |
| `:MDView file-log toggle` | none | The same toggle, spelled out — for a keymap that should read as an explicit action rather than relying on the bare form's implicit one. |
| `:MDView file-log on [path]` | optional path, `complete=file` | Enables persistent file logging (optionally setting its path). Output goes to `file_log_path` — default `stdpath('log')/mdview/relay-<timestamp>.log`, never a `logs/` dir in the cwd. |
| `:MDView file-log off` | none | Disables persistent file logging. |
| `:MDView file-log status` | none | Reports the current on/off state and path without changing anything. |
| `:MDView file-log path [value]` | optional value (a path, or `default`), `complete=file` | Sets the file log path; `~`/relative paths are expanded to absolute when the command runs, so a later `:cd` doesn't move the file. `path` alone reports the current path; `path default` restores the configured default. |
| `:MDView diagnose [path]` | optional output path, `complete=file` | Writes a full component-state diagnostics report (environment, deps, install cache, config, running session + live `/health` probe, browser URL, recent log ring) to a file and opens it. Session tokens in it are replaced by `<redacted>`. |
| `:MDView view <name>` | `tasks`\|`testing`, completed | Opens a built-in [generated view](generated-views.md#built-in-views) in the preview; its buffer opens in a small split where `r` renders it again, and a link clicked in the page opens the task or the spec in Neovim. Needs tasks.nvim resp. testing.nvim. |
| `:MDView controls [action]` | optional `on`\|`off`\|`toggle`, completed | Shows the preview with all controls around the document, or plain (`browser.controls`, default off); no argument toggles. |
| `:MDView edit [action]` | optional `on`\|`off`\|`toggle`, completed | Switches block editing in the preview (`edit_blocks`, default off); no argument toggles. |
| `:MDView lang [code] [tab-code]` | optional language code, `off`, `refresh`, `open`/`close`/`tabs` | Shows the preview in another language than the buffer (needs language.nvim); no argument reports the state. See [commands.md](commands.md). |
| `:MDView preview-tab` | none | Toggles an nvim-tab Markdown preview for the current buffer — a read-only, Treesitter-highlighted (falls back to Vim's bundled `syntax=markdown` if the parser isn't installed) mirror buffer in its own tab. **No browser, no relay server, no HTML rendering at all** — fully decoupled from `:MDView start`/the WASM pipeline; works standalone. If `mdview.config.defaults.open_preview_tab` is `true`, `:MDView start` opens this instead of the browser (the relay/WASM pipeline still runs in the background, so `:MDView open` can still open the browser later). See [`adapter/preview_tab.lua`](../lua/mdview/adapter/preview_tab.lua). |
| `:MDView standalone [file] [--no-browser] [--theme=<name>]` | optional file path, optional `--no-browser` flag, optional `--theme=` (look of this preview only) | Hands `file` (default: current buffer's file) to the relay binary's own `--watch` mode and steps out of the chain entirely: the relay watches the file on disk and previews it **as saved**, so the preview outlives `:qa` — no scroll sync, no cursor marker, no unsaved-buffer push. Needs a relay with `--watch` (v0.3.0+); probes the binary first and fails loudly if it's too old. `--no-browser` starts the relay without opening a tab and reports the URL instead. See [`docs/standalone.md`](standalone.md). |

### Live preview controls

These change the **open** preview tab without a reload: each sets the matching
`browser.*` config (so a re-opened tab keeps it) and, while a session runs,
pushes a `\x05` control update over the socket.

| Command | Args | Description |
| --- | --- | --- |
| `:MDView cursor [mode]` | optional `line`\|`caret`\|`block`\|`section`\|`off`\|`toggle`, completed | Sets the Neovim-cursor marker in the preview (`browser.cursor_marker`): `line` (full-width band over the cursor line), `caret` (exact cursor column, via inline source-position spans), `block` (a box over the character under the cursor; blinking via `browser.cursor_blink`), `section` (spotlight the current heading section, dim the rest), `off`. `toggle` flips `section` on and off. No argument reports the current mode. |
| `:MDView write [action]` | optional `on`\|`off`\|`toggle`, completed | Switches the cursor caret (`browser.cursor_marker = "caret"`) and block editing (`edit_blocks`) together, in one control update. Without a session, `on`/`toggle` starts the preview (like `:MDView start`) with both on. `off` switches both off (marker back to its earlier mode) and never stops the preview. `toggle` (no argument) is `off` when both are on, else `on`. |
| `:MDView sync [action]` | optional `pause`\|`resume`\|`toggle`, completed | Pauses/resumes the outgoing nvim→browser scroll sync. While paused, `CursorMoved` sends no pings, so you can jump to a reference spot without dragging a viewer along. Neovim-side only. No argument reports the state. |
| `:MDView refresh` | none | Re-reads the files changed on disk (never one with unsaved changes) and pushes every document the previews show again; the same as the Sync button of the group bar. |
| `:MDView pin [action]` | optional `on`\|`off`\|`toggle`\|`status`, completed | Holds the preview on the document it is showing instead of letting it follow the active buffer (`browser.behavior = "reuse"`). While pinned, everything another buffer would send into the pinned tab's room — content push, scroll ping, selection mirror, an auto-opened tab under `"new_tab"` — is dropped at the source; the pinned document's own edits and scrolling still go through. Neovim-side only, and session state rather than config: cleared by `:MDView stop` and by a fresh `:MDView start`. `off` also catches the tab up with the buffer you are in. No argument toggles. |
| `:MDView zoom [step]` | optional `+`\|`-`\|`reset`\|`<factor>`, completed | Adjusts the preview font-size zoom (`browser.zoom`). `+`/`-` step 10% (clamped 50–300%), `reset` = 100%, a bare number is a factor (`1.5`) or percent (`150`). No argument reports the current zoom. A number outside 50–300% is clamped **and said so** — `zoom 500` applies 300% and reports that it did, rather than silently applying something other than what was asked. A non-number is refused. |
| `:MDView images [mode]` | optional `inline`\|`collapsed`\|`off`\|`toggle`, completed | How the preview shows images; no argument or `toggle` goes through the three. Sets `browser.images` and pushes it to the open tab. |
| `:MDView source [action]` | optional `on`\|`off`\|`toggle`, completed | Switches the open preview between the rendered view and the Markdown source (same as the page's switch and `Alt+Shift+S`). The tab keeps the choice; no argument toggles. |
| `:MDView clickcursor [action]` | optional `on`\|`off`\|`toggle`, completed | A click on text in the preview puts the cursor there (`browser.click_sets_cursor`, default off); no argument toggles. |
| `:MDView tabbar [action]` | optional `on`\|`off`\|`toggle`, completed | A bar of the Neovim tabs at the top of the preview; a click switches Neovim to that tab (`browser.tab_bar`, default off). Sets the config and, while a session runs, pushes the list (or removes the bar) live; no argument toggles. |
| `:MDView bufferbar [action]` | optional `on`\|`off`\|`toggle`, completed | A bar of the listed Neovim buffers at the top of the preview; a click shows that buffer in the current window, the × next to it closes it (`:bdelete`; with unsaved changes `:bdelete!`, only after a second click) (`browser.buffer_bar`, default off). Same live behavior as `tabbar`. |
| `:MDView groupbar [action]` | optional `on`\|`off`\|`toggle`, completed | A bar of the Neovim tabs, each with its buffers; a click switches Neovim to that tab and buffer, `Ctrl+←/→` in the page to the previous / next buffer of the current tab (`browser.group_bar`, default on). In the file dialog of its icons (and of "Open…" in the buffer bar) a click on a path or on Tab, Split or Buffer opens the file and goes there, Shift+click opens it in the background, Ctrl/Cmd+click goes there and leaves the dialog open; Enter in the search field does the same with the first match; the red × of a file that is open as a buffer closes the buffer and leaves the dialog open; two buttons list Neovim's cwd or the folder of the document the page shows ([PREVIEW.md](FEATURES/PREVIEW.md#opening-a-file-open-the-explorer-and-the-case-icon)). Same live behavior as `tabbar`. |
| `:MDView reveal [action]` | optional `on`\|`off`\|`toggle`, completed | Reveals/hides all private blocks (```` ```private ````, rendered blurred by default) by toggling `.mdview-reveal-all` on the preview root. Live-only, nothing persisted; individual blocks also reveal on click. No argument toggles. |
| `:MDView paragraph [action]` | optional `on`\|`off`\|`toggle`, completed | Switches whether the preview tints the whole top-level block the Neovim cursor is in — paragraph, list, table, code block, quote, heading or frontmatter (`browser.cursor_paragraph`, default `off`). The color is the background of the highlight group `MdviewCursorParagraph` (the theme's own tint without one). Sets the config and, while a session runs, pushes a live `/control` update (`{ cursorParagraph = ..., cursorParagraphBg = ... }`). No argument toggles. See [PREVIEW.md](FEATURES/PREVIEW.md#cursor-paragraph-highlight). |
| `:MDView selection [action]` | optional `on`\|`off`\|`toggle`, completed | Switches whether the Neovim visual selection (`v`/`V`/`CTRL-V`) is mirrored into the preview as a live highlight (`browser.selection_sync`, default `off` — toggled on for as long as you are presenting; while editing, every drag reaching the browser is noise). Sets the config and, while a session runs, pushes a live `/control` update (`{ selection = ... }`); switching it off clears a highlight that is currently drawn. No argument toggles. |
| `:MDView spotlight [action]` | optional `on`\|`off`\|`toggle`, completed | Switches whether [spotlight.nvim](https://github.com/WKDSteve/spotlight.nvim)'s whole-file highlights are mirrored into the preview, in the same colors (`browser.spotlight_sync`, default `on`; a no-op without spotlight.nvim). Sets the config and, while a session runs, re-reads the spotlights and sends the relay the new state (`/spotlight`) — switching it off sends an empty state so the highlights already shown disappear. No argument toggles. |
| `:MDView blanklines [action]` | optional `on`\|`off`\|`toggle`, completed | Switches whether the preview shows every blank line between blocks as extra vertical space (`on`) or collapses runs of them to a single paragraph gap — CommonMark's own behavior, and the default (`off`). Sets `browser.preserve_blank_lines` and, while a session runs, pushes a live `/control` update (`{ blankLines = ... }`) so the open tab re-renders without a reload. No argument toggles. |
| `:MDView overlay [name] [action]` | optional overlay name + `on`\|`off`\|`toggle`, both completed | Toggles a preview overlay (`browser.overlays`) — `toc`, a floating outline with the current section highlighted, `magnifier`, the block under the cursor shown larger, or `keycast`, the keys pressed in Neovim (needs ui.nvim; `browser.keycast.scope`). No name lists the known overlays and their state. |
| `:MDView overlay list` | none | Lists the known overlays and whether each is on. |
| `:MDView breadcrumbs` | none | Shows the session breadcrumbs (document + nearest heading over time) as a Markdown outline in a scratch buffer. |
| `:MDView breadcrumbs export [path]` | optional output path, `complete=file` | Writes the breadcrumbs outline to a file (default `stdpath('log')/mdview-breadcrumbs.md`). Asks before it replaces a file at `[path]`; with `:MDView!` it does not. |
| `:MDView breadcrumbs clear` | none | Discards the recorded breadcrumbs. |

Every subcommand is an action module in [`bindings/usrcmds/`](../lua/mdview/bindings/usrcmds/),
one per file, aggregated into the `:MDView` route tree in
[`bindings/usrcmds/init.lua`](../lua/mdview/bindings/usrcmds/init.lua).

## Autocommands

Registered in the augroup `MdviewAutocmds` (unless a row says otherwise), created by [`mdview.bindings.autocmds.attach()`](../lua/mdview/bindings/autocmds/init.lua) and torn down together by `:MDView stop`.

The three `BufEnter` handlers (snapshot, buffer switch, and the enter half of the breadcrumbs) run behind **one** autocmd, [`bindings/autocmds/enter_hub.lua`](../lua/mdview/bindings/autocmds/enter_hub.lua), built on `lib.nvim`'s autocmd dispatcher. It is filtered by `ft_pattern` in Neovim itself, and the "is this buffer previewable" check and the normalized path are worked out once per event and handed to all three. They do not depend on each other's order; they run in the order the rows below are listed. The other rows are one handler per event and stay plain autocmds.

| Event | Module | Purpose |
| --- | --- | --- |
| `BufEnter` | [`bindings/autocmds/bufenter.lua`](../lua/mdview/bindings/autocmds/bufenter.lua) | Takes a session snapshot of the entered buffer. |
| `BufEnter` | [`bindings/autocmds/buffer_switch.lua`](../lua/mdview/bindings/autocmds/buffer_switch.lua) | Applies `browser.behavior` on a switch to another markdown buffer: `"reuse"` pushes it into the open tab's room (the tab follows you), `"new_tab"` opens a tab for it once, `"manual"` does nothing. Skipped entirely while a document pin is up (`:MDView pin`) and in `open_preview_tab` mode. |
| `BufDelete`, `BufWipeout` | [`core/closed_document.lua`](../lua/mdview/core/closed_document.lua) | Takes a closed document off the preview: the page shows the document in its place, else says that no document is open. Releases a pin on it. |
| `BufFilePost` | [`bindings/autocmds/live_push.lua`](../lua/mdview/bindings/autocmds/live_push.lua) | Announces a renamed document to the preview. |
| `ColorScheme`, `OptionSet background` | [`bindings/autocmds/cursor_paragraph_sync.lua`](../lua/mdview/bindings/autocmds/cursor_paragraph_sync.lua) | Re-sends the cursor paragraph color (`MdviewCursorParagraph`). |
| `TextChanged`, `TextChangedI` | [`bindings/autocmds/live_push.lua`](../lua/mdview/bindings/autocmds/live_push.lua) | Pushes the full current buffer content to the relay server for live preview. |
| `BufWritePost` | [`bindings/autocmds/live_push.lua`](../lua/mdview/bindings/autocmds/live_push.lua) | Same full push, triggered on save. |
| `CursorMoved`, `CursorMovedI` | [`bindings/autocmds/scroll_sync.lua`](../lua/mdview/bindings/autocmds/scroll_sync.lua) | Sends the cursor's line + total line count to the relay (throttled), so the browser preview scrolls to follow. Nvim-to-browser only. Gated behind `mdview.config.defaults.scroll_sync` (default `true`). |
| `ModeChanged` (into/out of `v`/`V`/`CTRL-V`), `CursorMoved` | [`bindings/autocmds/selection_sync.lua`](../lua/mdview/bindings/autocmds/selection_sync.lua) | Sends the current visual selection (mode, lines, byte columns) to the relay, throttled with a trailing update, so the browser preview highlights the same text — and clears it on leaving visual mode. Gated per event behind `browser.selection_sync` (default `false`), so `:MDView selection on` takes effect on the running session. |
| `User SpotlightChanged`, `ColorScheme`, `OptionSet background` | [`bindings/autocmds/spotlight_sync.lua`](../lua/mdview/bindings/autocmds/spotlight_sync.lua) | Re-reads spotlight.nvim's whole-file spotlights and palette, debounced, and sends them to the relay's `/spotlight` route when they differ from what it already has, so the preview paints the same highlights in the same colors. spotlight.nvim is optional: without it nothing here ever fires. Gated per event behind `browser.spotlight_sync` (default `true`), so `:MDView spotlight off` takes effect on the running session. |
| `TabNew`, `TabClosed`, `TabEnter`, `WinEnter`, `BufWinEnter`, `BufFilePost`, `WinClosed`, `BufAdd`, `BufDelete`, `DirChanged`, `BufModifiedSet` (Neovim 0.13+: `OptionSet modified`) | [`core/tab_bar.lua`](../lua/mdview/core/tab_bar.lua) | Sends the lists of Neovim tabs and buffers (for the tab, buffer and group bars) to the preview as one `/control` update, once per burst of changes. `BufWinEnter` also records which buffer was shown in which tab, for the group bar. Gated per event behind `browser.tab_bar` / `buffer_bar` / `group_bar` (default `false` / `false` / `true`; `browser.group_bar = false` leaves the group bar out), so `:MDView tabbar on` and the others take effect on the running session. |
| `BufReadPost`, `BufWritePost`, `BufNewFile`, `BufFilePost`, `BufDelete`, `BufWipeout`, `BufUnload`, `FileChangedShellPost`, `ModeChanged` (back to Normal) | [`bindings/autocmds/auto_reload.lua`](../lua/mdview/bindings/autocmds/auto_reload.lua) | Keeps the folder watchers in step with the loaded file buffers, pushes a buffer reloaded from disk into every preview that shows it, and retries what waited for Normal mode. Own augroup `MdviewAutoReload`; only with `browser.auto_reload`. |
| `CursorMoved`, `CursorMovedI`, `BufEnter` | [`bindings/autocmds/breadcrumbs.lua`](../lua/mdview/bindings/autocmds/breadcrumbs.lua) | Records session breadcrumbs (document + nearest heading, deduped on change) for `:MDView breadcrumbs`. Throttled. Gated behind `mdview.config.defaults.breadcrumbs` (default `true`). |
| `VimLeavePre` | [`bindings/autocmds/vim_leave.lua`](../lua/mdview/bindings/autocmds/vim_leave.lua) | Stops the relay server process so it doesn't outlive the Neovim session. **Not** pattern-restricted to markdown files — it must always fire regardless of which buffer is focused when Neovim quits. |

Two additional autocmd modules exist but are intentionally **not** wired up (`bindings/autocmds/on_text_change.lua`, `bindings/autocmds/bufwrite.lua`) — kept only for reference; `live_push.lua` supersedes both.

[`bindings/autocmds/preview_tab_sync.lua`](../lua/mdview/bindings/autocmds/preview_tab_sync.lua) registers its own `TextChanged`/`TextChangedI`/`BufWritePost` autocmds in a **separate** augroup (`MdviewPreviewTabSync`), created lazily the first time `:MDView preview-tab` opens a preview — independent of `MdviewAutocmds` and `:MDView start`/`:MDView stop`'s lifecycle entirely.

### Event this plugin fires

In the preview, a right-click (or the Menu key / Shift+F10) on a buffer of the buffer or group bar, or on a file of the file dialog, opens a menu (copy paths, save, rename, close, move, sort, open); Shift + right-click keeps the browser's menu. See [`docs/FEATURES/PREVIEW.md`](FEATURES/PREVIEW.md#buffer-bar-and-group-bar).

`User UiTablineReordered` (`data = { bufnr }`): a click-drag in the preview's buffer or group bar moved a buffer in the tabline of the current tab. It is the event ui.nvim's own movers announce, so a host that keeps an order of its own can set it again; mdview also listens to it, to redraw its bars.

## Keymaps

mdview.nvim defines no keymaps by default — only the `:MDView` command above. One action has an opt-in keymap in the config ([`bindings/keymaps.lua`](../lua/mdview/bindings/keymaps.lua)):

| Config key | Mode | Maps to |
| --- | --- | --- |
| `keymaps.write = "<lhs>"` | normal | `:MDView write toggle` (cursor caret + block editing together) |

```lua
require("mdview").setup({ keymaps = { write = "<leader>mw" } })
```

For anything else, map a subcommand directly, e.g.:

```lua
vim.keymap.set("n", "<leader>mp", "<cmd>MDView start<cr>", { desc = "mdview: start preview" })
vim.keymap.set("n", "<leader>mq", "<cmd>MDView stop<cr>", { desc = "mdview: stop preview" })
```

Since these are plain `vim.keymap.set` calls with a `desc`, they show up correctly in [which-key.nvim](https://github.com/folke/which-key.nvim) without any extra integration needed.
