# Commands

mdview.nvim registers a single `:MDView <subcommand>` command (built via
[`lib.nvim.bindings.usercmd.composer`](https://github.com/WKDSteve/lib.nvim)), with
`<Tab>` completion for every subcommand and typed argument below.

| Command | Description |
| --- | --- |
| `:MDView start [file] [cwd=…] [port=N]` | Start the relay and open the preview for the current buffer (or the given file: a relative path is relative to the current directory, and the unsaved text of the buffer that has exactly that file open wins over the file on disk; blanks in the name need no quotes). The file is loaded without a window, the current buffer stays; as with any preview, `browser.behavior = "reuse"` then follows the buffer you edit or switch to (`:MDView pin` holds a document, once its buffer is the current one). A file that does not exist, or is not one mdview previews, is reported and no relay is started. `cwd=`/`port=` override `server_cwd`/`server_port` for that spawn only. |
| `:MDView stop` | Stop the relay, detach autocommands, and (in isolated mode) close the browser. |
| `:MDView toggle [file] [cwd=…]` | Start if stopped, stop if running. |
| `:MDView open` | Re-open a browser tab against the already-running session (does not start a new relay). Its Lua function `require("mdview").open()` also takes a `render` callback that turns a scratch buffer into a [generated view](generated-views.md). |
| `:MDView standalone [file] [--no-browser] [--theme=<name>]` | Preview via the relay's own file watcher, with no Neovim in the chain — outlives `:qa` (file on disk only; needs a relay with `--watch`, v0.3.0+). See [standalone.md](standalone.md). |
| `:MDView theme [name]` | Switch the preview theme at runtime (`github` \| `dark-dimmed` \| `plain` \| `tokyonight` \| `catppuccin`, optionally `-light`/`-dark`, or `nvim` / `nvim:<colorscheme>` for a Neovim colorscheme); no argument reports the current theme. |
| `:MDView view <tasks\|testing>` | Show a built-in [generated view](generated-views.md#built-in-views): the open tasks of tasks.nvim by area, or the last recorded test run of the working directory (testing.nvim). `r` in its buffer renders it again. |
| `:MDView preview-tab` | Toggle the in-Neovim tab preview (works standalone, no server needed). |
| `:MDView refresh` | Re-read the files changed on disk (never one with unsaved changes) and push every previewed document again; the Sync button of the group bar. Needs a running session. |
| `:MDView weblogs` | Show the relay's captured stdout, including `[client]` browser-side diagnostics. |
| `:MDView log [trace\|debug\|info\|warn\|error]` | Show mdview's internal log ring, optionally filtered to a level and above. |
| `:MDView log export [path]` | Export the internal log ring to a file. Asks before it replaces one that is there; `:MDView! log export` does not ask. The path is the rest of the line, so it may hold blanks (also for `diagnose` and `breadcrumbs export`). |
| `:MDView file-log` / `file-log toggle` | Toggle persistent file logging of the relay's stdout, then report the state. |
| `:MDView file-log on [path]` | Enable persistent file logging (optionally set its path). A file that is there, is not empty and does not begin like an mdview log (`[mdview`) is refused and left as it is; an mdview log is appended to. |
| `:MDView file-log off` | Disable persistent file logging. |
| `:MDView file-log status` | Report persistent file logging state without changing anything. |
| `:MDView file-log path [value]` | Set the file log path (`value` is a path or `default`); omit `value` to report the current path. |
| `:MDView diagnose [path]` | Write a full component-state diagnostics report to a file and open it. Asks before it replaces a file at `[path]`; `:MDView! diagnose` does not ask. |
| `:MDView cursor [line\|caret\|block\|section\|off\|toggle]` | Set/toggle how the Neovim cursor is marked in the preview; no argument reports the current mode. See [PREVIEW.md](FEATURES/PREVIEW.md#neovim-cursor-marker). |
| `:MDView clickcursor [on\|off\|toggle]` | A click on text in the preview puts the cursor there (off by default); no argument toggles. See [PREVIEW.md](FEATURES/PREVIEW.md#click-sets-the-cursor). |
| `:MDView tabbar [on\|off\|toggle]` | A bar of the Neovim tabs at the top of the preview; a click there switches Neovim to that tab (off by default); no argument toggles. See [PREVIEW.md](FEATURES/PREVIEW.md#tab-bar). |
| `:MDView bufferbar [on\|off\|toggle]` | A bar of the listed Neovim buffers at the top of the preview; a click there shows that buffer in the current window, the × next to it closes it (unsaved changes only after a second click) (off by default); no argument toggles. See [PREVIEW.md](FEATURES/PREVIEW.md#buffer-bar-and-group-bar). |
| `:MDView groupbar [on\|off\|toggle]` | A bar of the Neovim tabs, each with the buffers shown in it; a click on a buffer switches Neovim to that tab and buffer, a click on the tab number to the tab (on by default, `browser.group_bar`); no argument toggles. See [PREVIEW.md](FEATURES/PREVIEW.md#buffer-bar-and-group-bar). |
| `:MDView controls [on\|off\|toggle]` | Show the preview with all controls around the document (side bars, outline, options, commands), or plain; no argument toggles. See [PREVIEW.md](FEATURES/PREVIEW.md#all-controls-in-the-browser). |
| `:MDView edit [on\|off\|toggle]` | Click a block in the preview (heading, paragraph, list item, code block, table, quote), or reach it with Tab and press Enter, to edit its source lines; the edit is written back to the buffer as one undo step. Off by default; no argument toggles. See [PREVIEW.md](FEATURES/PREVIEW.md#block-editing). |
| `:MDView write [on\|off\|toggle]` | Write in the browser: switches the cursor caret (`cursor caret`) and block editing (`edit`) together. Without a running preview, `on`/`toggle` starts one (like `:MDView start`) with both already on. `off` switches both off (the marker goes back to what it was before) and **never stops the preview**, so the same command switches writing on again. `toggle` (also no argument) is `off` when both are on, otherwise `on` — a mixed state turns both on. Optional keymap: `keymaps = { write = "<lhs>" }` in `setup()` (none by default). See [PREVIEW.md](FEATURES/PREVIEW.md#block-editing). |
| `:MDView paragraph [on\|off\|toggle]` | Tint the block the Neovim cursor is in (paragraph, list, table, code block, quote, heading, frontmatter) in the preview, or stop; no argument toggles. Off by default. Color from the highlight group `MdviewCursorParagraph`. See [PREVIEW.md](FEATURES/PREVIEW.md#cursor-paragraph-highlight). |
| `:MDView selection [on\|off\|toggle]` | Mirror the Neovim visual selection (`v`/`V`/`CTRL-V`) into the preview as a highlight, or stop mirroring; no argument toggles. Off by default — switch it on while presenting. See [PREVIEW.md](FEATURES/PREVIEW.md#visual-selection-mirror). |
| `:MDView spotlight [on\|off\|toggle]` | Mirror [spotlight.nvim](https://github.com/WKDSteve/spotlight.nvim)'s highlights into the preview, or stop mirroring (and remove the highlights already shown); no argument toggles. On by default; a no-op without spotlight.nvim. See [PREVIEW.md](FEATURES/PREVIEW.md#spotlight-mirror). |
| `:MDView sync [pause\|resume\|toggle]` | Pause/resume Neovim → browser scroll sync (and the cursor marker) without tearing down the session. See [PREVIEW.md](FEATURES/PREVIEW.md#scroll-sync-pauseresume). |
| `:MDView pin [on\|off\|toggle\|status]` | Hold the preview on the document it is showing instead of letting it follow the active buffer; no argument toggles, `off` catches the tab up with the buffer you are in. See [PREVIEW.md](FEATURES/PREVIEW.md#document-pinning). |
| `:MDView zoom [+\|-\|reset\|<factor>]` | Adjust the preview's font-size scale; no argument reports the current zoom. See [PREVIEW.md](FEATURES/PREVIEW.md#preview-zoom). |
| `:MDView overlay <name> [on\|off\|toggle]` / `:MDView overlay list` | Mount/unmount a named overlay on the preview, or list known overlays and their state. See [PREVIEW.md](FEATURES/PREVIEW.md#overlays-floating-table-of-contents). |
| `:MDView breadcrumbs` / `breadcrumbs export [path]` / `breadcrumbs clear` | Report, export, or clear the session's visited-section outline. See [PREVIEW.md](FEATURES/PREVIEW.md#breadcrumbs-session-outline). |
| `:MDView images [inline\|collapsed\|off\|toggle]` | Show images in place, as alt text that opens on click, or not at all. See [RENDERING.md](FEATURES/RENDERING.md#images). |
| `:MDView source [on\|off\|toggle]` | Show the Markdown source or the rendered view in the preview; no argument toggles. See [PREVIEW.md](FEATURES/PREVIEW.md#source-view). |
| `:MDView reveal [on\|off\|toggle]` | Reveal/hide private (fenced) blocks in the preview; no argument toggles. See [RENDERING.md](FEATURES/RENDERING.md#private-blocks). |
| `:MDView lang [<code>\|off\|refresh\|open <code>\|close <code>\|all\|tabs]` | Show the preview in another language than the buffer (`en`, `fr`, ...), translated line for line by language.nvim; `off` restores the original at once, `refresh` translates the current document again now; `open <code>` opens one more browser tab for another language (several at once: the original in Neovim, Spanish in one tab, Italian in another, all following the buffer), `close` forgets them, `tabs` lists them; no argument reports the state (language, trigger, engine, progress, tabs). Tab-completes the common codes. Not available in standalone mode. See [PREVIEW.md](FEATURES/PREVIEW.md#display-language-translated-preview). |
| `:MDView blanklines [on\|off\|toggle]` | Toggle blank-line handling in rendered output. See [RENDERING.md](FEATURES/RENDERING.md#blank-line-handling). |

File logging is opt-in and off by default — nothing is written to disk until
you run `:MDView file-log on`.

`:MDView standalone` starts a preview that survives closing this Neovim: the
relay watches the file on disk itself, with no Neovim in the chain. It previews
the file as saved (no unsaved-buffer push, no scroll sync).
[standalone.md](standalone.md) covers it and the `scripts/mdview-bg.*` terminal
wrappers.

Run `:checkhealth mdview` to verify dependencies (lib.nvim, curl, tar) and
whether the relay binary and client bundle are cached.
