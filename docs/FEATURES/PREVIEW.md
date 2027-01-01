# Preview

Getting a Markdown document on screen, and keeping it there in sync with
whatever you're doing to it.

## Two-way sync

The preview is not a mirror: **changes travel in both directions.** The editor
drives the browser, and the browser writes back into the buffer.

- **Neovim → browser:** the text on every change and on save, scroll position,
  the cursor marker, the visual selection, spotlight highlights, fence colors,
  a translated view, and the document you switch to.
- **Browser → Neovim:** [block editing](#block-editing) (click a block, edit its
  source lines), [task-list checkboxes](#task-list-checkbox-sync),
  [text fields](#text-field-sync), and — opt-in — [reverse scroll](#reverse-scroll-browser--neovim)
  and [click-to-navigate](#click-to-navigate).

What makes the write-back safe to leave on:

- **One undo step.** In `:MDView start` the edit replaces only the lines it
  names, so marks, folds and the rest of the undo history stay; `u` takes it
  back. Standalone, the relay rewrites the file instead (atomically where the
  folder allows).
- **Never over newer text.** Every write-back carries the lines as the browser
  rendered them. If the buffer (or the file) holds something else there now, the
  edit is refused, the tab says "Not saved: …", and the buffer's real text is
  pushed back — nothing is silently overwritten.
- **Out of your way while you type.** In Insert mode a change from the browser
  waits until you stop (a key in the last second) and says so; if you merely
  stand in Insert mode it applies at once as its own undo step.
- **In order.** Changes from the browser reach a buffer in the order they were
  made, one queue per buffer.
- **The right document.** With `browser.behavior = "reuse"` one tab follows the
  active buffer; a write-back goes to the document Neovim last put on screen,
  and a tab that is behind is told and asked to try again.

- **Module:** `lua/mdview/adapter/inbound_poll.lua`, `native/server/internal/source/`, `src/client/render/`
- **Config:** `sync_checkboxes` (default on), `sync_fields` (default on), `edit_blocks` (default off; `:MDView edit`), `experimental.reverse_scroll`, `experimental.click_navigate` — see [../configuration.md](../configuration.md)

## Live browser preview

`:MDView start [file] [cwd=…]` spawns the relay binary (downloading it on
first use), attaches the plugin's autocommands, and opens a browser tab
against the current buffer (or the given file). `:MDView stop` tears all of
that back down — relay process and autocommands. The preview tab waits for the
next start ([tab reuse](#reusing-the-tab-of-an-ended-session)) or closes; in
isolated browser mode the browser mdview started is closed. `:MDView toggle` is a thin start/stop dispatcher, and
`:MDView open` re-opens a tab against an already-running session without
spawning a second relay.

- **Module:** `lua/mdview/bindings/usrcmds/start/`, `lua/mdview/adapter/runner.lua`, `native/server/main.go`
- **Usercmds:** `:MDView start`, `:MDView stop`, `:MDView toggle`, `:MDView open` — see [../BINDINGS.md#user-commands](../BINDINGS.md#user-commands)
- **Config:** `server_port` (default `43219`; the relay picks the next free port if taken)

### Forcing a port for one run (2026-08-24)

`:MDView start port=43000` overrides `server_port` for that spawn only —
closing the flag/option audit's entry. The config key exists, but it is the
wrong tool when the reason is a firewall rule or a port-forward that has to
match exactly, on one machine: editing a config everyone else shares to
answer a local constraint.

`port=` rather than `--port`, because `cwd=` is already this command's
convention and one shape for both beats two.

Applied to the live config and restored right after the spawn, since
`adapter/server_args` reads `config.defaults.server_port` at spawn time and
sits several layers down. Restoring is what keeps it a one-run override —
otherwise the next plain `:MDView start` would silently inherit it. Out of
range (1–65535) is refused; with a server already running it is ignored with
a warning, exactly as `cwd=` is.

## Picture files

Entering a buffer on a picture (`.png`, `.jpg`, `.jpeg`, `.gif`, `.webp`, `.bmp`,
`.svg`) shows the picture in the preview; going back to Markdown shows the text
again. `any_file` is not needed (release v0.4.18 or newer, see
[installation](../installation.md#features-and-the-release-they-need)). Saving the buffer loads the picture again. A file
changed by another program is picked up when you come back from another document.

The page loads the file from the relay as an `<img>`, so an SVG runs no script and
loads nothing. The relay serves only files of the picture's own folder (symlinks
and junctions that lead elsewhere are refused) and none over 32 MiB. The tab
cannot edit a picture. `:MDView images` applies to it as well. Only the preview
follows: what Neovim itself shows for the buffer is unchanged.

## Live push on edit and save

`TextChanged`/`TextChangedI` push the full buffer to the relay so the preview
follows every edit, not just saves; `BufWritePost` does the same on save.
Edits are throttled — a push inside `live_push_throttle_ms` is deferred to a
single trailing push rather than dropped or sent per keystroke — but the
save-triggered push is never throttled, so `:w` always reaches the browser
immediately.

- **Module:** `lua/mdview/bindings/autocmds/live_push.lua`
- **Autocmds:** `TextChanged`, `TextChangedI`, `BufWritePost` — see [../BINDINGS.md#autocommands](../BINDINGS.md#autocommands)
- **Config:** `live_push_throttle_ms` (default `150`)

## Closing the document

A document you close in Neovim (`:bdelete`, `:bwipeout`, the × of a bar or of
the file dialog) leaves the preview:

- With `browser.behavior = "reuse"` the page shows the document that took its
  place, or one that another window of the Neovim tab shows.
- Is there none, the page says `No document is open in Neovim.` It says so after
  a reload too, and nothing can be written back to the closed file.
- Opening the file again shows it again.

Going to a terminal, a file tree or a help page closes nothing: the page keeps
the document.

A [pin](#document-pinning) on a closed document is released. Tabs of other
display languages follow the main tab. With `"new_tab"` or `"manual"` the tab of
the closed document says so, and shows the file when you open it again. A tab
that a link opened ([several tabs](#several-tabs)) keeps its document.

If a page still shows a closed document, the Sync button puts it right.

- **Module:** `lua/mdview/core/closed_document.lua`
- **Autocmds:** `BufDelete`, `BufWipeout`

## Reload on external changes

Neovim only notices that a file was changed by another program (Claude editing
it, a formatter, `git checkout`) on `:checktime`, which it runs when it gets the
focus -- and even then only for buffers that a window shows. A hidden buffer, or
one in another tab, stayed stale, and so did the preview of it, until it was
entered by hand. While a session runs, mdview therefore keeps them current
itself:

- it watches the folders of the loaded file buffers and checks them right after
  something there changed (no polling);
- every `browser.auto_reload_ms` (default 5 s) it checks all of them as a safety
  net, for what a folder watcher does not see (network drives);
- after a reload, from mdview or from Neovim itself, the document is pushed into
  **every** preview that shows it, not only the one in front.

Only a buffer **without unsaved changes** is reloaded. With changes of your own,
the buffer is left alone and the group and buffer bars mark it with `⚠` (the
preview keeps showing your buffer); Neovim warns about the file on the next
focus, as before. A deleted file is left alone too. While Neovim is in a
command line or a pending operator nothing is reloaded, in Insert or Visual mode
only the buffer under the cursor waits.

The **Sync button** at the start of the group bar (the circular arrows), and
`:MDView refresh`, do the whole round at once: reload what changed and push
every previewed document again. (`:MDView sync` is something else: it pauses the
scroll sync.)

`browser.auto_reload = false` turns the watching off; the button still works.
Neovim 0.13 and later also watch the files of `'autoread'` buffers themselves
and reload them whatever this option says; `:set noautoread` turns that off.

On Windows a watched folder can keep its parent from being renamed while the
session runs.

- **Module:** `lua/mdview/bindings/autocmds/auto_reload.lua`
- **Config:** `browser.auto_reload` (default `true`), `browser.auto_reload_ms` (default `5000`)

## Scroll sync (Neovim → browser)

`CursorMoved`/`CursorMovedI` send the cursor's line (and total line count) to
the relay, throttled, so the browser scrolls to follow — line-accurate via
comrak's `data-sourcepos` output, not a percentage-of-file estimate. Where the
line lands in the viewport is configurable: glued near the top, or mirroring
the cursor's relative height inside the Neovim window.

- **Module:** `lua/mdview/bindings/autocmds/scroll_sync.lua`, `src/client/render/scrollSync.ts`
- **Autocmds:** `CursorMoved`, `CursorMovedI`
- **Config:** `scroll_sync` (default `true`), `scroll_sync_throttle_ms` (default `150`), `scroll_sync_mode` (`"top"` default, or `"cursor"`), `scroll_sync_top_offset` (default `0.08`)

## Neovim cursor marker

The preview highlights whatever the Neovim cursor is currently on, in one of
four modes: `line` (a full-width band over the whole source line, every
visual line of it when it wraps; the column does not move it), `caret` (an exact
inline caret, byte-accurate via the renderer's `data-sp` spans — see
[RENDERING.md](RENDERING.md#source-position-mapping)), `block` (the same
position, drawn as a box over the whole character under the cursor — a wide
character or a tab gets a wide box, and at the end of the line the box is one
character wide — so it reads from a distance; it is steady unless
`browser.cursor_blink` is set, and never blinks under `prefers-reduced-motion`;
colors via `--cursor-block-bg` / `--cursor-block-border`; on a blank line or in
a code block, where no character can be measured, it falls back to the line
band like `caret` does), or `section`
(spotlight the enclosing heading section — the mode `:MDView cursor toggle`
flips on and off, since it's the one most likely to be toggled repeatedly
while presenting). Changing the mode updates the shared config (so the next
browser URL carries `?cursor=`) and, if a session is already running, pushes
a live control update — no reload needed either way.

- **Module:** `lua/mdview/bindings/usrcmds/cursor.lua`, `lua/mdview/adapter/control.lua`
- **Usercmds:** `:MDView cursor [line|caret|block|section|off|toggle]` (no argument reports the current mode)
- **Config:** `browser.cursor_marker` (default `"line"`), `browser.cursor_blink` (block marker only)
- **URL:** `?cursor=block`, `?blink=<ms>`

## Cursor paragraph highlight

On top of the cursor marker, the preview can tint the whole block the Neovim
cursor is in, so whoever reads along sees which part of the document is being
worked on. A block is a paragraph (the text up to the next blank line), or a
whole list, table, code block, block quote, heading or the frontmatter table —
each counts as one block, also when it has blank lines inside (a fenced code
block, a loose list). A cursor on a blank line between two blocks highlights
nothing, however many blank lines there are, also when some of them hold only
spaces. The blank lines of a fenced code block left open at the end of the
file are code the block shows, so they belong to it. The mapping uses the
rendered document's `data-sourcepos`, so it matches what the preview shows; raw
HTML blocks carry no source position and are never highlighted.

Off by default: the line band of the cursor marker already shows where the
cursor is, and a second tint the size of a block, moving with every keystroke,
is more noise than help while editing. Switch it on with `:MDView paragraph`
while presenting or reading along on a second screen.

The color is the background of the highlight group `MdviewCursorParagraph`
(links followed), e.g. `vim.api.nvim_set_hl(0, "MdviewCursorParagraph", { bg =
"#2a3350" })`. Without a background on that group the preview uses its theme's
own faint tint, which suits light and dark preview themes alike; a color from
the group is used as is, so pick one that suits the preview theme. The color is
read for every tab opened (`:MDView start`, `:MDView open`, the tab per
document a buffer switch opens), with every `:MDView paragraph` and, while the
highlight is on, again after every `:colorscheme` or `'background'` change, so
the open tabs follow the new color without a toggle. `:MDView paragraph` and
the colorscheme update both reach every tab, also with `browser.behavior =
"new_tab"` / `"manual"` and whichever buffer is current, an unnamed one
included: they go to the documents this Neovim pushed into a tab, and of those
only to the ones the relay reports a connected tab for (one request per open
tab, not per document edited). With no tab open yet, the next one opened
carries the setting. A `'background'` switch, which fires both the option and
the colorscheme event, sends one update.

`:colorscheme` runs `:highlight clear`, which also empties a group you defined
once in your config. mdview then keeps the color the group had last, so the tab
does not fall back to the theme's tint, and a tab opened later gets that color
too; a colorscheme that defines the group itself replaces it. To pick the color
per colorscheme (or to make the group survive for Neovim itself), define it in
a `ColorScheme` autocmd -- mdview reads
the group one tick after the event, so your autocmd always runs first:

```lua
local function paragraph_hl()
  vim.api.nvim_set_hl(0, "MdviewCursorParagraph", { bg = "#2a3350" })
end
paragraph_hl()
vim.api.nvim_create_autocmd("ColorScheme", { callback = paragraph_hl })
```

To go back to the theme's tint, clear the group (`nvim_set_hl(0,
"MdviewCursorParagraph", {})`) and run `:MDView paragraph on` (or a toggle that
switches it on), which reads the group as it is, forgets the kept color and
sends the theme's tint to every open tab. Nothing else forgets the kept color;
`:MDView paragraph off` leaves it alone.

- **Module:** `lua/mdview/core/cursor_paragraph.lua`, `lua/mdview/bindings/usrcmds/paragraph.lua`, `lua/mdview/bindings/autocmds/cursor_paragraph_sync.lua`, `src/client/render/cursorParagraph.ts`
- **Usercmds:** `:MDView paragraph [on|off|toggle]` (no argument toggles)
- **Config:** `browser.cursor_paragraph` (default `false`); rides the scroll-sync ping, so it needs `scroll_sync` on

## Visual selection mirror

What you select in Neovim with `v` / `V` / `CTRL-V` is highlighted in the
preview, live, as you drag it. It exists for showing a document to other
people — a lecture, a screen share, a walkthrough of a checklist or README:
pointing at something in Neovim is invisible to an audience looking at the
browser tab, and selecting it says "this part, here" in the window they are
actually watching.

All three visual modes are mirrored, in their own shape: charwise flows from
the start column to the end column across lines, linewise covers whole lines,
blockwise draws the column range on every line it spans. The highlight follows
the selection while it grows (throttled, with a trailing update so the final
position always arrives) and disappears the moment you leave visual mode.

**Off by default**, and meant to be toggled on for as long as you are showing
the document to someone: `:MDView selection` flips it. While you are editing
rather than presenting, every `v`/`V` drag reaching the browser is noise — the
audience would watch you select things you are only operating on, and off costs
nothing. Switching it on prepares the tab right away (the mirror needs the
renderer's source-position spans, so the tab re-renders once — better at the
toggle than in the middle of the first thing you point at); switching it off
clears a highlight that is currently drawn rather than stranding it there.

It is drawn as rectangles over the document, positioned from the renderer's
`data-sp` source-position spans (see
[RENDERING.md](RENDERING.md#source-position-mapping)) — not by wrapping the
selected text in markup, which could not express a selection that crosses
element boundaries. Fenced code blocks carry no inline spans, so their columns
are resolved from the block's own line structure instead; a block that the
Shiki highlighter rebuilt wholesale loses its source positions and is skipped
rather than guessed at.

- **Module:** `lua/mdview/bindings/autocmds/selection_sync.lua`, `src/client/render/selectionMarker.ts`, `src/client/render/sourcePos.ts`
- **Usercmds:** `:MDView selection [on|off|toggle]` (no argument toggles)
- **Config:** `browser.selection_sync` (default `false`), passed to the client as `?sel=1` when on

## Spotlight mirror

The highlights you set with [spotlight.nvim](https://github.com/WKDSteve/spotlight.nvim)
show up in the preview too: mark `SYSsystosca` or `400 (Bad Request)` in Neovim
and every occurrence in the rendered document is marked in the browser, in the
same color, within about a second. It exists for the document you share or read
back — a log analysis full of code blocks, a case write-up — where the markers
you made while working would otherwise stay behind in the editor.

What is mirrored is spotlight.nvim's **whole-file** spotlights (`toggle`/`add`,
every occurrence). "This occurrence only" spotlights (`toggle_here`) are pinned
to a buffer position, which the rendered document has no counterpart for, and
are left out.

The search follows Neovim's rules, not the browser's: the text is matched
**literally** (never as a regex) and **case-sensitively** (unless that spotlight
was created with `ignore_case`); a spotlight made from a visual selection matches
any **substring**, one made from a word only **between word boundaries**. It
looks through everything the preview renders as text — paragraphs, headings,
lists, tables, inline `<code>` and `<pre>` blocks, including a token a code
highlighter has split across several `<span>`s — but never across two blocks and
never inside `<script>`, `<style>` or a form field. A spotlight in **line mode**
tints the whole line (inside a `<pre>`) or block around its matches, more softly
than the match itself, which is drawn on top. Where two spotlights overlap, the
higher color slot wins.

Colors come from Neovim, not from the preview's theme: the eight slots
(`Spotlight1..8`) are read from the live highlight groups, so a colorscheme or
`'background'` switch changes them in the browser as well. A **re-render** (every
buffer change) repaints the highlights, as do removing a spotlight, `clear` and
switching spotlight sets.

It is painted with the CSS Custom Highlight API where the browser has it, which
leaves the document's DOM exactly as rendered; elsewhere matches are wrapped in
`<mark class="spotlight spotlight-N">`. At most `browser.spotlight_max_matches`
matches (default 500) are painted per spotlight, so a token that occurs fifty
thousand times in a log cannot make every render slow; a spotlight that hit the
limit is reported in `:MDView weblogs`.

**On by default, and a no-op without spotlight.nvim.** The mirror is independent
of spotlight.nvim's own persistence: a spotlight that is not persisted for the
file is mirrored all the same, because it is on screen. What leaves Neovim is the
spotlight *texts* and colors, to the loopback relay and the preview tabs of this
session — but if a shared screen or a tab left open must not show what you
marked, switch it off: `browser.spotlight_sync = false`, or `:MDView spotlight
off` for the running session (which also removes the highlights already shown).

How it travels: spotlight.nvim fires a coalesced `User SpotlightChanged`;
mdview re-reads `require("spotlight").spotlights()` and `colors()`, debounces,
and POSTs one JSON object — only when it differs from what the relay already
has — to the relay's `/spotlight` route. The relay broadcasts it to every tab
(`\x07`-prefixed) and keeps the latest, so a tab that is opened or reloaded
later is seeded with the current highlights straight away. A relay that does not
know the route (an old `install.version` pin of your own) is reported once.

- **Module:** `lua/mdview/bindings/autocmds/spotlight_sync.lua`, `lua/mdview/core/spotlight_mirror.lua`, `lua/mdview/adapter/ws_client.lua` (`send_spotlight`), `native/server/main.go` (`handleSpotlight`), `src/client/render/spotlightMirror.ts`
- **Usercmds:** `:MDView spotlight [on|off|toggle]` (no argument toggles)
- **Config:** `browser.spotlight_sync` (default `true`), `browser.spotlight_max_matches` (default `500`)


## Scroll sync pause/resume

`:MDView sync [pause|resume|toggle]` freezes the nvim→browser scroll sync
(and cursor marker) at runtime without tearing down the session — useful for
jumping to a reference spot in the buffer without dragging the viewer along.
No argument reports whether sync is currently paused.

- **Module:** `lua/mdview/bindings/usrcmds/sync.lua`, `lua/mdview/bindings/autocmds/scroll_sync.lua`
- **Usercmds:** `:MDView sync [pause|resume|toggle]`

## Document pinning

`:MDView pin` holds the preview on the document it is currently showing, and
stops it following the active buffer.

Under the default `browser.behavior = "reuse"` there is one preview tab and it
follows you: switch Markdown files in Neovim and the browser switches too.
That is right while writing and wrong while reading. Opening a second file to
check something — a spec, a README, notes — takes the document you were looking
at off the screen, and nothing puts it back but switching to it again. It is
worst in the case the preview exists for: presenting, where the audience is
watching the tab and not your editor.

A pin freezes the tab on one document, and is deliberately asymmetric. Traffic
from **other** buffers that would land in the pinned tab's room is dropped at
the source — the content push, the scroll ping, the selection mirror, and (in
`"new_tab"` behavior) auto-opened tabs. The **pinned document's own** traffic
is untouched: edit it, scroll it, select in it, and the preview follows along
exactly as before. So a pin is a filter on which buffer may drive the tab, not
a pause switch on the session.

The gate is the room the traffic is headed for, not the buffer it came from.
Under `"new_tab"` / `"manual"` every document has [a room of
its own](#per-document-rooms), so a push from another buffer reaches a tab of
its own and takes nothing away from the pinned one — pinning does not block it.
Blocking there would turn a pin into a global mute, which is not what it means.

`:MDView pin off` releases it and immediately catches the tab up with the
buffer you are actually in, rather than leaving it on the released document
until the next buffer switch happens to move it.

A pin is session state, like the room key of the open tab: it is cleared by
`:MDView stop` and by a fresh `:MDView start`, since it held *that* tab on
*that* document and means nothing without it. `:MDView open` is the one thing
that moves a live pin instead of being blocked by it — it re-points the tab at
the current buffer on purpose, so the pin comes along. Closing the pinned
document in Neovim releases the pin (see [closing the document](#closing-the-document)).

- **Module:** `lua/mdview/core/pin.lua`, `lua/mdview/bindings/usrcmds/pin.lua`, `lua/mdview/bindings/autocmds/buffer_switch.lua`
- **Usercmds:** `:MDView pin [on|off|toggle|status]` (no argument toggles)
- **Config:** none — a pin is runtime session state, not a setting; it interacts with `browser.behavior`

## Preview zoom

`:MDView zoom [+|-|reset|<factor>]` adjusts the preview's font-size scale at
runtime — handy for a screen share, where the viewer's own downsampling
already costs legibility, without zooming the whole browser window. Accepts
a relative step (`+`/`-`, 0.1 per press, clamped to 50%–300%), `reset` (back
to 100%), or an explicit factor/percentage (`1.5` or `150` both mean 150%).
Persists into the shared config so a reopened tab starts at the same zoom
(`?zoom=`), and pushes a live update to an already-open tab.

**An out-of-range number is clamped and says so** (2026-08-24). The value was
always clamped — the audit's entry about "no visible clamping/validation"
described where the check sits, not its absence — but `zoom 500` quietly
applied 300%, so what happened differed from what was asked with nothing
said. It now reports the requested value, the allowed range, and what it
used. A non-number is refused, as before.

- **Module:** `lua/mdview/bindings/usrcmds/zoom.lua`
- **Usercmds:** `:MDView zoom [+|-|reset|<factor>]` (no argument reports the current zoom)
- **Config:** `browser.zoom` (default `1.0`)

## Overlays (floating table of contents)

`:MDView overlay <name> [on|off|toggle]` mounts/unmounts a named overlay on
top of the rendered preview without a reload — three overlays ship: `toc`, a
floating outline with the current section highlighted as the cursor/scroll
position moves, `magnifier` (focus zoom: the block under the cursor is shown
larger, for whoever watches a shared tab), and `keycast` (below). `:MDView overlay list` (or a bare
`:MDView overlay`) reports every known overlay and whether it's currently on.
An overlay switched on without a session, or set in `setup()`, shows in the
next tab (`?overlays=`). The
Neovim-side manifest (`M.known` in the module below) has to stay in sync
with the overlay names the client actually registers
(`src/client/render/overlays/index.ts`) when a new one is added.

- **Module:** `lua/mdview/bindings/usrcmds/overlay.lua`, `src/client/render/overlays/index.ts`
- **Usercmds:** `:MDView overlay <name> [on|off|toggle]`, `:MDView overlay list`
- **Config:** `browser.overlays.<name>` (per-overlay boolean, default off)

## Keycast overlay

`:MDView overlay keycast on` shows the keys pressed in Neovim as a pill at the
bottom of the preview (`<C-w>`, `<Esc>`, `:w<CR>`, `j×3`), fading out about
1.5 s after the last key — for a lecture or a screen recording of a shared
preview, so the audience sees what is typed. `:MDView overlay keycast off` (or
`toggle`) hides it again at once.

**Privacy.** What you type is private, so the overlay is off by default
(`browser.overlays.keycast = false`) and its scope starts at the narrowest:

| `browser.keycast.scope` | Shows |
| --- | --- |
| `"normal"` (default) | only commands: keys typed in Normal, Visual and Operator-pending mode (motions, `dd`, `<C-w>l`). No text: nothing typed in Insert or Replace mode, on the command line (`:let $TOKEN=...`, `:!curl -u user:pw`, a `/` search — the `:` or `/` that opens it is shown, the rest is not; the command a mapping runs is typed there too), in Select mode or in a `:terminal` |
| `"insert_protected"` | Insert-mode and command-line text too, but never a key typed into password-like input: while `inputsecret()` or `input()` waits, in a `buftype=prompt` buffer, in a secret `ui.kit` prompt, in a buffer of ui.screenkey's `hide = { buftypes, filetypes }` lists (your own denylist), or in a `:terminal` (a `sudo`, `ssh` or `gpg` password cannot be told from other text there). The key that submits such a prompt is hidden too; the keys right before and after it are shown |
| `"all"` | every key, password prompts and the terminal included — only for a preview nobody else sees |

**Known limit, every scope:** a password a plugin reads key by key with
`getchar()`/`getcharstr()` (a loop that opens no prompt) cannot be told from
a command — Neovim marks nothing about such a read — so it is shown. Switch
the overlay off (`:MDView overlay keycast off`) before typing a password into
such a plugin. The keys go to the loopback relay and the preview tabs only,
never anywhere else; they go over the loopback connection, never into a
file, and the relay does not keep them: a tab opened or reloaded later shows
nothing typed before.

**Needs ui.nvim.** The capture, the key names and the protection are
ui.nvim's (`ui.screenkey.subscribe`, the same capture as its `:UI screenkey`
HUD), so they are not written twice. mdview binds to it softly: without
ui.nvim, or with one that predates `subscribe`, `:MDView overlay keycast on`
says the overlay is unavailable and captures nothing.

**Cost.** `vim.on_key` is attached only while the overlay is on *and* a
session runs, and detached when either ends. Keys are sent in batches — at
most one POST to `/keys` every 120 ms while typing, carrying the whole
current line, one request at a time (a newer line replaces one still waiting) —
never one request per keystroke.

- **Module:** `lua/mdview/core/keycast.lua`, `src/client/render/overlays/keycast.ts`
- **Relay:** `POST /keys` (`native/server/main.go`, `handleKeys`), broadcast to every tab with the `\x08` prefix, not stored
- **Usercmds:** `:MDView overlay keycast [on|off|toggle]`
- **Config:** `browser.overlays.keycast` (default `false`), `browser.keycast.scope` (default `"normal"`)

## Breadcrumbs (session outline)

A rough Markdown outline of which document and heading section was visited
when, recorded across the whole preview session — a human-facing summary
for writing follow-up notes after a call, distinct from `:MDView log` (the
internal structured log ring covered in [OPERATIONS.md](OPERATIONS.md)).
`:MDView breadcrumbs` opens the outline in a scratch buffer; `export
[path]` writes it to disk (default `stdpath("log")/mdview-breadcrumbs.md`);
`clear` drops everything recorded so far.

- **Module:** `lua/mdview/bindings/usrcmds/breadcrumbs.lua`, `lua/mdview/core/breadcrumbs.lua`
- **Usercmds:** `:MDView breadcrumbs [export [path] | clear]`

## Reverse scroll (browser → Neovim)

The complement of the above, opt-in: scrolling the preview tab moves the
Neovim cursor to match. Implemented by polling the relay's `/scrollback`
mailbox (a single-slot "latest scroll ratio" value, not a queue), so it
follows with a small lag rather than instantly.

- **Module:** `native/server/internal/relay/scrollbox.go`, `/scrollback` route in `native/server/main.go`
- **Config:** `experimental.reverse_scroll` (default `false`)

## Click-to-navigate

Clicking a relative link in the preview doesn't let the browser follow it —
there's no web server behind those paths — it instead sends the href to
Neovim via the relay's `/nav` queue (polled while a session is active), and
Neovim opens the target document, which flows back into the preview through
the normal push path. External links, in-page anchors, and absolute or
protocol-relative paths are left to the browser untouched, as are Shift and Alt
clicks. Ctrl/Cmd and middle click open the target in a
[tab of its own](#several-tabs).

**In-page anchors jump in the preview.** A click on `[Setup](#setup)` (a table
of contents, say) scrolls the preview to that heading. The rendered headings
carry no `id`s, so the browser alone would not move; the anchor is resolved by
GitHub slug the same way the hover popup resolves it (`#setup-1` is the second
"Setup"). An anchor that names a real element `id` (footnotes) stays with the
browser. Always on, independent of `click_navigate`; the URL hash is not
changed. Module: `src/client/render/anchorJump.ts`.

- **Module:** `src/client/render/clickNav.ts`, `native/server/internal/relay/nav.go`
- **Config:** `experimental.click_navigate` (default `true` — the one `experimental.*` flag on by default)

## Several tabs

Ctrl/Cmd click or middle click on a relative link opens the target in a
preview tab of its own (`browser.link_click = "new_tab"` swaps the two). The
editor keeps its window and buffer; the target is loaded as a listed buffer.

- Such a tab keeps its document: it gets every edit of it, while the main tab
  goes on following the active buffer. A plain click on a link inside it
  navigates that tab only.
- A document that already has a tab gets the current text instead of a second
  tab (a browser does not let a page be brought to the front from outside).
- All tabs are editable alike (checkboxes, text fields, and block editing while
  `:MDView edit` is on). A change goes into the buffer of **that tab's**
  document, loading it again if you closed it, and is saved like any
  write-back.
- Zoom, images, blank lines, overlays and `:MDView edit` reach every tab; the
  cursor marker, scrolling and selection follow the main tab only. A
  [pin](#document-pinning) holds the main tab, not these.
- Needs a relay and client of the same release or newer (see
  [installation](../installation.md#features-and-the-release-they-need)); an
  older one follows the link in the same tab.

- **Module:** `lua/mdview/core/side_tabs.lua`, `src/client/render/clickNav.ts`

## Reusing the tab of an ended session

After `:MDView stop` or quitting Neovim the tab stays and says it is waiting.
The next `:MDView start`, from this or another Neovim, takes it over: the tab
shows the new document and no second one opens. With no waiting tab, a new one
opens as usual (the start waits at most about a second for one).

- The tab finds the new relay only on the **same port**.
- It waits 30 minutes, then says the session is gone.
- The old session token never leaves the tab, and the new preview address goes
  to it encrypted with a key derived from the old one, so a program that took
  over the port meanwhile learns nothing it can use. Neovim keeps two hashes of
  the token, never the token (`stdpath("state")/mdview/orphan_tabs`).
- Needs release v0.4.8; with an older one the tab closes with the session.
- `browser.reuse_orphan_tab = false` closes the tab with the session. Tabs of
  linked documents close either way.

- **Module:** `lua/mdview/core/orphan_tab.lua`, `native/server/handoff.go`, `src/client/render/orphan.ts`

## Click sets the cursor

With `:MDView clickcursor on` (or `browser.click_sets_cursor = true`) a click
on text in the preview moves the Neovim cursor to that line and column, and the
preview's cursor marker moves there with it. Off by default.

- Links, checkboxes, text fields, buttons and blurred private blocks keep their
  own click. While `:MDView edit` is on, a click edits the block instead.
  Dragging to select text is no click.
- Where the page knows no exact column (images, tables), the cursor goes to the
  start of the block's line. A translated preview sets the line only.
- If no window shows the document (a [tab of its own](#several-tabs)), it is
  shown in the current window.

- **Module:** `src/client/render/clickCursor.ts`, `native/server/cursor.go`, `lua/mdview/adapter/inbound_poll.lua` (`handle_cursor`)

## Tab bar

With `:MDView tabbar on` (or `browser.tab_bar = true`) the preview shows the
Neovim tabs as a bar at the top: the tab number and the file name of the window
in front of each tab, the current tab underlined. A click on another tab
switches Neovim to it, and the preview follows the document there as on any
buffer switch. Off by default.

- The bar follows Neovim: it changes when a tab is opened, closed or entered,
  or the window in front shows another buffer. It never marks a tab current by
  itself, so a switch Neovim did not make leaves it where it was.
- A tab whose window shows nothing the preview can show (a terminal, a code
  file) is in italics; clicking it switches Neovim all the same, and the
  preview keeps the last document.
- While Neovim is not in Normal mode (typing, a command line, a pending
  operator) a click does not switch: the page says so, and the bar stays on
  the tab Neovim is in.
- Clicks travel the same way as [click-to-navigate](#click-to-navigate), so
  they need `experimental.click_navigate` (on by default); without it the bar
  only shows the tabs. It is meant for the one tab that follows Neovim
  (`browser.behavior = "reuse"`); with a tab per document every tab shows it.
- Too many tabs to fit: the bar scrolls sideways.

- **Module:** `lua/mdview/core/tab_bar.lua`, `src/client/render/tabBar.ts`, `lua/mdview/adapter/inbound_poll.lua` (`handle_nav`)

## Buffer bar and group bar

Two more bars of the same kind, each switched on its own; the buffer bar is
off by default, the group bar on (`browser.group_bar = false` leaves it out):

- **Buffer bar** (`:MDView bufferbar`, `browser.buffer_bar`): the listed
  buffers (as `:ls` shows them), the one in the current window underlined. A
  click shows that buffer in the current window (`:buffer N`), or moves to a
  window of the current tab that already shows it.
- **Group bar** (`:MDView groupbar`, `browser.group_bar`, on by default): each
  tab as a group, its number first, then its buffers. The current tab's group is outlined;
  in another tab the buffer in front is underlined dashed. A click on a buffer
  switches Neovim to that tab and then to that buffer there (to the window
  that shows it, or `:buffer N` in the tab's current window); a click on the
  number switches to the tab only.

**Right-click** (or the Menu key / Shift+F10) on a buffer of either bar opens a
menu of what ui.nvim's tabline menu offers: copy the absolute path, the
relative path or the file name (to Neovim's `+` register), save, rename the
file (a saved file, never over another), close (this one, the others, those
left or right, the saved ones; unsaved changes are kept), move and sort by
name. A file in the file dialog has one too: open it (here, in a tab, in a
split, in the background) or copy its path or name. Shift + right-click keeps
the browser's own menu; on a touch screen a long press drags the buffer.

### Files that belong together: one color

With open files from several places (a few repositories, several folders of
notes) the bars can show at a glance which belong together: the buttons of one
group carry the same color strip on top, in the buffer bar, in the group bar,
and on the row of an open file in the file dialog. The group's name is in the
button's title and in its accessible name, so color is never the only sign.
It is off by default; who says what belongs together is not mdview's call:

- **A provider**, for a plugin that knows (it acts at once):
  `require("mdview").register_buffer_group(name, fn)` with
  `fn(path) -> { key = string, label = string } | nil`. The same `key` is one
  group; `label` is its name. With several providers the first that names a
  group wins. `unregister_buffer_group(name)` takes one back;
  `refresh_buffer_groups()` asks again after the answers changed. A function
  that raises an error, or answers something else, leaves the buffer without a
  group, with one warning, and the bars carry on. Answers are remembered per
  path (the bars are sent on every window change), so a provider may look at
  the disk; a renamed buffer is asked again.
- **`browser.buffer_colors`** for everyone else: `"project"` (one group per
  repository), a list of folders (each direct subfolder is a group), or your
  own function of the same shape as a provider. `"off"` switches providers off
  as well. A provider wins over the setting where it names a group.

Eight colors are handed out in the order the groups appear and a group keeps
its color for as long as one of its buffers is listed, so two groups never
share one while there are at most eight; from the ninth on they repeat. With
fewer than two groups open nothing is colored. The color is chosen in the
client from a number (1 to 8); group names go to the page as text only. The
strip's colors are at least 3:1 against the bars, which are dark in every
theme. Needs a client from release v0.4.21 or newer (`docs/installation.md`).

**Ctrl+←/→** anywhere in the preview switches to the previous / next buffer
of the current tab's group, as a click on it would; past the last buffer comes
the first again. Without a group bar it steps through the buffer bar. The keys
are left alone in a text field (there they jump by words) and while a dialog is
open; pressed quickly several times, each press steps on from the buffer the
one before asked for, even before Neovim has shown it.

Which buffers belong to a tab: the ones shown in one of its windows, and the
ones that were shown there before during the session, as long as they are
still listed. Neovim itself keeps no such list; this is what scope-style
plugins mean by it. A buffer opened with `:badd` and never shown is in the
buffer bar, but in no group.

**The order of the buffers.** Without a buffer line plugin both bars go by
buffer number, as `:ls` does. A buffer line that keeps an order per tab in
`vim.t.bufs` (ui.nvim, NvChad) sets it instead, so the bars show the buffers
as the tabline does:

- In the **group bar** each tab lists the buffers of its `vim.t.bufs` in that
  order, and after them the buffers of the tab that are not in it (in buffer
  number order). A buffer in `vim.t.bufs` belongs to the tab even if it was
  never shown there. Entries that are no listed buffer are left out.
- In the **buffer bar** the current tab's `vim.t.bufs` comes first, then every
  other listed buffer. The buffer bar lists all buffers, and Neovim has no
  order for all of them but the buffer number; the one order you see next to
  it is the tabline of the tab you are in, so that is where it agrees.
- A buffer **dragged** in a bar, or moved with **Alt+←/→**, moves in
  `vim.t.bufs` too: of the tab whose group it was dragged in, or of the
  current tab from the buffer bar. The tabline is redrawn and
  `User UiTablineReordered` fires, as when ui.nvim moves one. A buffer moved
  in the buffer bar to a place outside the current tab's order stays in that
  order where it was.
- A buffer moved **in Neovim** (ui.nvim's keymaps, a session restoring
  `vim.t.bufs`) moves in the bars after `User UiTablineReordered` or
  `SessionLoadPost`, and in any case with the next change the bars follow
  (another buffer, window or tab). No autocmd fires for a tab variable, so a
  plugin that writes `vim.t.bufs` without either event is followed only then.

A buffer with unsaved changes has a `●` after its name in both bars.

Each buffer has a **×** next to it that closes it (`:bdelete`); the windows
that showed it stay open and show their alternate buffer (`:b#`) or the
buffer used last instead (an empty one when there is no other). A buffer with
unsaved changes is not closed by a plain click: the × turns into a red
**Discard?**, and only a second click within four seconds closes it and
throws the changes away (`:bdelete!`), which cannot be undone. In the group
bar the × closes the buffer itself, so it leaves every group.

With more than one bar on they stack: tabs, buffers, groups, the document under
them. Everything else is as in the tab bar: the bars follow Neovim and never
move by themselves, a click while Neovim is not in Normal mode does not
switch, clicks need `experimental.click_navigate`, and a bar with too many
entries scrolls sideways.

### Opening a file: Open…, the explorer and the case icon

The buffer bar ends in **Open…**; the group bar starts with a column of icons
that stays put while the groups scroll sideways under it: the **file
explorer** icon (an open folder) and, above it, the **case** icon (a
briefcase) when `browser.case_dir` names a folder. Open… and the explorer icon
show the files under Neovim's working directory, the case icon the files
under `browser.case_dir`, in a dialog with a search field: every word typed
must appear in the path, file names that start with the first word come
first, Enter opens the first match. A pick opens the file in Neovim's current
window (`:edit`), so it becomes a buffer like any other and the preview
follows it.

At the right end of every row are buttons for the places: **Tab** (a new
tab, `:tabedit`), **Split** (`:split` of the current window) and **Buffer**
(the current window, like a click on the path). The path and the three buttons
follow the same rules:

| Mouse | In the search field | The file | Neovim and the preview | The dialog |
|---|---|---|---|---|
| Click | Enter | opens in that place | switch to it at once | closes |
| Shift+click | Shift+Enter | opens in that place in the background | stay on the document they show | stays open |
| Ctrl+click, Cmd+click | Ctrl+Enter, Cmd+Enter | opens in that place | switch to it at once | stays open |

In the background a tab or split is really made, only nothing goes there; a
path or **Buffer** has no place of its own then, so the file is just listed in
the bars (`:badd`). While the dialog stays open, the rows already opened are
marked and the status line says what happened. The preview shows what
`mdview` previews: a file it does not (a `.lua` file without `any_file`)
opens in Neovim and the preview stays where it is.

A file that is already open in Neovim as a buffer has a red **×** before those
buttons. It closes the buffer as the × of the bars does: windows that show it
stay open and show another buffer, and with unsaved changes it first turns into
**Discard?** and needs a second click. The dialog stays open, with its search
and its scroll position, so several files can be closed one after the other. The
× comes and goes with what happens in Neovim while the dialog is open. It is
shown for listed buffers of the folder shown, for at most 200 of them; a buffer
of another folder is closed in the bars. While the dialog is open its status
line repeats the messages of Neovim ("notes.md closed").

Two buttons at the top of the dialog go back and forth between two folders;
each says which one it is, and the one that is listed is marked (✓):

- **Neovim's cwd** lists the working directory of Neovim. The dialog opens with
  it.
- **Folder of the document** lists the folder of the document this page shows,
  also while the preview is [pinned](#document-pinning). With no document open,
  or one that is no file, the button is off and says why.

When Neovim shows another document while the dialog is open, the button means
the folder of that one; the list stays until you click. The buttons need a
client with this feature (v0.4.20 or newer).

The **Folder** field below them lists another folder: type a
path and press Enter (or *Show*). `~` and `$VARS` are expanded; a relative
path is taken from the folder shown, so `..` goes up one. The case folder is
set like this:

```lua
require("mdview").setup({
  browser = {
    case_dir = "~/Cases", -- the case icon opens the explorer here; nil: no icon
  },
})
```

The list leaves out hidden files and folders and `node_modules`, `target`,
`dist`, `__pycache__`, goes at most 8 folders deep and stops after 2000 files
(the dialog says so). Only a file Neovim listed in the dialog can be opened,
and only while it still lies under the listed folder once symlinks are
resolved: the browser can ask for the names in a folder, but never for a file
that was not in such a list. A folder that does not exist, or a pick while
Neovim is not in Normal mode, opens nothing and says why in the preview.

The file opens in an **editor window**: with a file tree focused (a pinned
window, E1513) it goes to the window used last, or to any other ordinary
window of the tab, or to a new one next to the tree; the same holds for a click
in the buffer or group bar and for "Open in a new Neovim buffer"
(`lua/mdview/core/target_win.lua`).

- **Module:** `lua/mdview/core/tab_bar.lua`, `lua/mdview/core/file_picker.lua`,
  `src/client/render/tabBar.ts`, `src/client/render/filePicker.ts`

## All controls in the browser

"Show all controls" at the end of the group bar (or `:MDView controls on`) puts
the controls around the document:

- **Side bars** for files, view, writing, presenting, language and session, with
  the switches that are used most.
- **Over the document:** Rendered or Source, Edit, Hold, Copy, and the outline.
- **Outline** on the right: the headings, where you are, and words, lines and
  tasks of the file.
- **Status bar:** whether Neovim answers, scrolling along, saved or not,
  language, style and zoom.
- **Options:** every setting the page may change, by group and with a search.
  "Only in the config" lists the others, each with the reason.
- **Ctrl+K** (Cmd+K on a Mac): all commands, each with its `:MDView` command.

A switch does what its command does, and a command run in Neovim moves the
switch. mdview remembers what was changed here, and `setup()` wins
([how](../configuration.md#what-the-browser-remembers)). In a narrow window the
side bar and the outline lie over the document; Escape closes them. Which panel
is open and "Use the full width" are kept by the browser.

Without the controls the page fetches nothing of them. They need a way back to
Neovim, such as `experimental.click_navigate` (on by default); when Neovim does
not answer, the side bar says so, and the outline, Copy and Source still work.
`:MDView standalone` does not have them; the
[local app](../standalone.md#the-local-app--mdview-without-neovim) always does.

- **Module:** `src/client/frame/`, `src/client/render/controlsButton.ts`, `lua/mdview/bindings/usrcmds/controls.lua`, `lua/mdview/core/remember.lua`
- **Usercmds:** `:MDView controls [on|off|toggle]`
- **Config:** `browser.controls` (default `false`)

## Messages in the preview

What Neovim has to tell the person at the preview (a buffer was closed, a file
was not opened, Neovim is busy) appears as a short message at the bottom right
for a few seconds. Its color says what kind it is: **green** for something that
worked ("notes.md closed", "Opened notes-copy.md in Neovim"), **amber** for
something that did not happen but is no fault (Neovim is busy, a buffer has
unsaved changes, "Already open in another tab"), **red** for a failure
("Not opened: …: E1513"), and **blue** for plain information. A message
without a kind is shown red, so an unknown one is never taken for a success.

**"Neovim is busy" with a button.** A request (open a file, switch or close a
buffer, a new buffer) is refused while Neovim is not in Normal mode, because it
would cut into what you are doing there. When leaving the mode loses nothing
(visual and select mode, a pending operator, insert and replace mode) the
message has a button, **Escape to Normal mode**: one click presses `<Esc>` in
Neovim and then does what was asked, with no second pick. Not offered in a
command line (what is typed there would be dropped). The request is kept for 30
seconds; after that the button only says it has expired.

- **Protocol:** the control message has `notice` (text, at most 200
  characters) and `noticeKind` (`ok`, `info`, `warn`, `error`; anything else
  counts as `error`). The text is shown as text, never as markup. A notice may carry
  `noticeAction` (`{ id = "normal", label = … }`; only known ids, the label is
  text cut to 40 characters); the click sends `mdview-tab:act:<id>`.
- **Module:** `src/client/render/toast.ts`, `src/client/render/controlMessage.ts`,
  `lua/mdview/core/busy.lua`, `lua/mdview/adapter/control.lua` (the senders: `core/tab_bar.lua`,
  `core/file_picker.lua`, `core/new_buffer.lua`, `core/side_tabs.lua`)

## Task-list checkbox sync

Ticking a GFM task-list checkbox (`- [ ]` / `- [x]`, also in a numbered list
such as `1. [ ]` or `1) [ ]` and inside block quotes, `> - [ ]`) in the preview writes the
change back to the source, so it persists instead of reverting on the next
re-render. comrak already emits the checkbox with `data-sourcepos` on its list
item, so the client knows the exact source line; on toggle it POSTs
`<line>:<0|1>` to the relay's `/toggle` bridge. How that's applied depends on
who owns the document:

- **Standalone** (`:MDView standalone`, `mdview-server --watch`): the relay owns
  the file, so it flips just that one marker character in place and its watcher
  re-broadcasts — every open tab updates.
- **`:MDView start`**: the buffer may hold unsaved edits the relay must not
  clobber, so the toggle is queued and Neovim drains it (via the same inbound
  poller as click-to-navigate) and edits the buffer itself, then pushes.

Only the one marker character changes — indentation, quote and list markers,
line ending and the item text are all preserved. A line that no longer holds a
task marker (a re-render racing a rapid edit) is left untouched rather than
corrupted. The same goes for a box the preview shows but cannot write back, such
as one in a list inside a list item (`- - [ ] a`): it goes back to what the
source says, and the preview says "Not saved: …".

Which buffer is written is decided by Neovim, not by the request: it is the
document Neovim last pushed into the tab's room (a content push or a buffer
switch records it, and announces it to the tab). That matters under
`browser.behavior = "reuse"`, where one tab follows the active buffer and its
room key stays the path of the first document, and for a tab that was reloaded
and has not been told which document it shows. The tab also names the document
it believes it shows (the `doc` parameter); a request that names another one
than the room holds is dropped (the tab is behind) instead of guessed at, and
only a buffer mdview itself previews is ever written to. A toggle carries the
text of its line, so one that arrives after another write-back moved the lines
does not tick the neighbour. Text-field sync and [block editing](#block-editing)
work the same way.

- **Module:** `src/client/render/taskToggle.ts`, `native/server/internal/source/toggle.go`, `native/server/internal/relay/toggle.go`, `/toggle` route in `native/server/main.go`; `:MDView start` buffer edit in `lua/mdview/adapter/inbound_poll.lua`
- **Config:** `sync_checkboxes` (default `true`; `false` renders checkboxes read-only. The browser→Neovim poll keeps running while another feature needs it, such as `experimental.click_navigate`, on by default)

## Text field sync

The same idea extended to editable text fields. Writing a raw-HTML field in the
Markdown source with a `name`:

```html
Title: <input type="text" name="title">

<textarea name="notes" rows="4">initial content</textarea>
```

renders it editable; committing an edit (blur / Enter — **not** every keystroke,
so a re-render never yanks the field out from under you while typing) writes the
value back to the source. Because raw HTML carries no `data-sourcepos` (unlike a
GFM task item), the field can't be located by line — instead it's matched by its
`name` attribute: the relay/Neovim scans the source for `name="…"` and rewrites
just that `<input>`'s `value` or that `<textarea>`'s body. The value is
HTML-escaped on the way in, so it round-trips and can't break out of the tag or
inject markup (`</textarea><script>` becomes inert escaped text). In
`:MDView start` only the lines that differ are replaced in the buffer, so marks,
folds and extmarks on the lines around the field stay where they are.

`name` must be unique within the document (it's the anchor). The tag is read
attribute by attribute: `name` and `value` may be double- or single-quoted, a `>`
inside a quoted value does not end the tag, and `data-name`, `username` or
`data-value` are other attributes. The sanitizer permits `<input>` `name`/`value`/
`placeholder` and `<textarea>` `name`/`placeholder`/`rows`/`cols` — never
`formaction`, `form`, or any `on*` handler, so a hostile field still can't act.

- **Module:** `src/client/render/fieldSync.ts`, `native/server/internal/source/field.go`, `native/server/internal/relay/field.go`, `/field` route in `native/server/main.go`; `:MDView start` buffer edit in `lua/mdview/adapter/inbound_poll.lua`; sanitizer allowlist in `native/wasm-render/src/lib.rs`
- **Config:** `sync_fields` (default `true`; `false` renders these fields read-only)

## Block editing

Click a block in the preview — a heading, paragraph, list item, code block,
table or quote — and it is replaced by a text field holding that block's
**source lines**. Commit with blur or Ctrl+Enter (Enter in a one-line field);
Esc discards. The edit is written back to the source and flows through the normal
push path, so the block comes back rendered from what you wrote.

**One switch for writing:** `:MDView write` turns block editing and the cursor
caret on together (and starts the preview if none runs); `:MDView write` again
turns both off while the preview keeps running. Map it with
`keymaps = { write = "<leader>mw" }` in `setup()` if you like (no default keymap).

**Raw source, not WYSIWYG.** The rendered HTML has lost the Markdown (link
targets, emphasis markers, table alignment), and turning edited HTML back into
Markdown is lossy. The renderer's `data-sourcepos` already says which lines a
block came from, so those lines are what you edit. A heading is a one-line
input with its `#`s, so changing the level is just editing them.

**Stale edits are refused.** The edit carries the lines as they were rendered
(`expected`); the receiving side applies it only while the document still holds
exactly those lines there. Edited in Neovim in between, the preview shows a short
note ("Not saved: …") and Neovim warns, instead of one side overwriting the other.

- **`:MDView start`**: Neovim replaces only that line range of the buffer (marks,
  folds and the rest of the undo history stay), as **one undo step** — `u` takes
  the edit back. The buffer is then modified; save as usual. The buffer is the
  one of the document Neovim last pushed into the tab's room (also under
  `browser.behavior = "reuse"`, where the tab follows the active buffer), and
  only a buffer mdview itself previews is ever edited, never just any loaded one.
  An edit that finds the buffer changed, not modifiable, or the document on
  screen different is refused and the tab says why ("Not saved: …"). While you
  are typing in Insert mode in that buffer (a key in the last second) the edit
  waits, up to about five seconds, and says so; if you merely stand in Insert
  mode it is applied at once, as its own undo step. A CRLF file loaded as `unix`
  (lines ending in `^M`) is edited and keeps its endings.
- **Standalone** (`:MDView standalone`, `mdview-server --watch … --edit`): the relay
  replaces the lines in the file. Everything outside the range stays byte for byte
  (also a file whose lines end differently), the trailing newline is kept, and it
  is written atomically (temp file + rename; on Windows a rename blocked by another
  program is retried for a few tens of milliseconds, comparing the file again each
  time). In a folder that takes no new file it is rewritten in place instead, after
  the same comparison but not atomically. A symbolic link stays a link: the
  file it points at is rewritten. A **hard link** is not preserved: the rename
  gives the edited name a new file, so another name linked to the old one keeps the
  old text, and owner and ACL entries of the old file are not carried over (the
  permission bits are). The relay refuses an edit (403) unless it was
  started with `--edit`, and one that finds the file changed on disk (409).
- Changes from the preview reach a buffer **in the order they were made** (one queue per
  buffer), and any that cannot be applied -- the lines moved, the line is no longer a
  checkbox, the field is gone, the buffer is read-only -- say so ("Not saved: …" in the
  tab, a warning in Neovim) and the tab gets the buffer text back. A tab that is behind
  (its document ping was lost) is told what is shown and asked to try again. Renaming the
  shown buffer (`:file`, `:saveas`) announces the new path to the tab.
- While an editor is open, incoming renders are held back and run when it closes,
  so a push never pulls the field out from under you.
- Not editable: the frontmatter table (it has no source position), private
  blocks (the click is their reveal), a display language / `browser.transform`
  preview (the lines it shows are not the buffer's), and links, checkboxes and
  form fields, which keep their own job.
- Also not editable (nor can its checkboxes be ticked): a document with a lone CR
  line ending (a `\r` in the middle of the text that is no part of a CRLF). The
  renderer counts it as a line break, the relay and Neovim do not, so the block line
  numbers would name other source lines. The click says so; edit such a file in
  Neovim. A CR that ends the text is fine: a CRLF file loaded with `fileformat=unix`
  ends that way.
- `:MDView edit on|off` is remembered by the tab across a reload (per tab and
  session, in `sessionStorage`); a new session starts from `edit_blocks` again.
- A tab that follows the active buffer (`reuse`) renders by the document on screen,
  not by the first one: switching from Markdown to a code file and back changes the
  renderer with the ping that names the document. The relay keeps the latest such
  ping per room and replays it to a tab that joins later, so a reloaded tab knows its
  document too.
- Inside the field Tab indents (nested lists, code); Shift+Tab, Ctrl/Cmd+Enter or a click
  elsewhere leave it and commit. The field grows with its content.
- A checkbox or text field the relay refuses to save is put back (checkbox) and the
  preview says "Not saved: …"; a 403 reads "read-only" only when the file is, otherwise
  "refused". A checkbox line longer than 2048 bytes is ticked without the stale-line check.
- Leaving the window (alt-tab) does not commit half-typed text (an unchanged
  editor is closed, so the preview does not stand still); moving focus elsewhere
  in the page commits. Enter that confirms an IME composition is not a commit.
  A block of one line commits on Enter (Shift+Enter adds a line break); a longer
  one on Ctrl+Enter. The editor is a textarea either way, so pasted lines are
  kept and a paragraph can be split.
- A block that contains a private block (a list item or a quote around a
  ` ```private ` fence) is not editable either: its source lines hold the
  hidden text.
- With the keyboard alone: Tab to a block, Enter opens it.
- Not yet: keeping what you typed when an edit is refused.

**Off by default**, because a click on text would otherwise open an editor.
`:MDView edit [on|off|toggle]` switches it for the running session (an open
editor is closed without sending when switched off); `edit_blocks = true` makes
it the default.

- **Module:** `src/client/render/blockEdit.ts`, `native/server/internal/source/edit.go`, `native/server/internal/relay/edit.go`, `/edit` route in `native/server/main.go`; `:MDView start` buffer edit in `lua/mdview/adapter/inbound_poll.lua` (`handle_edit`); `lua/mdview/bindings/usrcmds/edit.lua`
- **Usercmds:** `:MDView edit [on|off|toggle]`
- **Config:** `edit_blocks` (default `false`), passed to the client as `?edit=1`; standalone: `--edit` on the relay

## Display language (translated preview)

The buffer stays as it is (say, German); the preview shows another language
(say, English). Switch it on in the setup or at runtime:

```lua
require("mdview").setup({ browser = { display_lang = "en" } })
```

```vim
:MDView lang en        " the preview shows English, the buffer is untouched
:MDView lang           " report: language, trigger, engine, translating 3/12 ...
:MDView lang refresh   " translate the current document again now
:MDView lang off       " the original again, at once
```

It is **off by default**, and nothing of your text goes to any translation
engine until you switch it on. Right before the first request of a session the
message names the engine the text goes to (it follows `language.nvim`'s
configuration, the fallback chain included, so the engine named is the one that
really gets the text; it is named again if another engine takes over). With an
engine that is not usable nothing is sent and there is no notice, only the
failure message. Switching it off sends nothing any more: a run in flight is
cancelled, its late answers are dropped, and the original of every document a
tab shows goes out again at once.

**How it works.** mdview is a text mirror: every push into the preview passes
one place (`core/mirror.lua` into `core/display.lua`). The translation is done
by [language.nvim](../companion-plugins.md) (`translate_markdown`, with `deepl`,
`google`, `shell`, `custom` or the `ai` engine through ai.nvim). It is looked up
with `pcall(require)` and is never a hard dependency: without it mdview warns
once and the preview stays original. Code, link targets, front matter, HTML and
placeholders never go to the engine, an unusable paragraph stays original, and
the result has **exactly as many lines as the buffer**. That is what keeps every
line-based feature valid without a change in the browser: scroll sync, the
cursor marker, click-to-navigate, task-checkbox sync and the fenced-code spans
(`browser.highlighter = "nvim"`).

**Stale-while-revalidate.** A push is never delayed by the translation:

1. a valid text goes out at once: every paragraph whose translation is cached is
   translated, the rest is original (nothing leaves the machine for this step).
   For an edit of a document that was shown before, this is a plain line
   comparison instead (the translation around the edited lines is kept, the
   edited lines are original until the pause), because the cache lookup parses
   the whole document (about 0.4 s at 20 000 lines) and an edit pushes every
   150 ms. The comparison is made with the text the push before it showed, so
   edits in several places one after the other (under the `save` and `manual`
   triggers no run finishes in between) and an edit while a run is still going
   (it keeps what that run translated so far) all stay cheap. An edit that
   touches the structure takes the cache lookup after all:
   it can change what the lines around it are, and in-page links follow the
   translated headings. That is an edit (old or new text) of
   - a fence, a math block, an HTML comment, or a line that opens or closes an
     HTML block (`<pre>`, `<script>`, `<div>`, `</pre>`, `<?php`, also in a
     quote),
   - a heading, a setext underline (`===`, `---`, also one anywhere in the
     block below the edit: the edited lines are the text of that heading), a
     thematic break, or the line of a front matter,
   - the first two lines of the document (a front matter is decided there; with
     a `---` front matter, up to its first line with content),
   - a blank line added, removed or filled while an HTML block starts in the
     block above it, or above a line that depends on an open paragraph (a lone
     tag, indented code).

   The lines around such an edit are not part of it: typing into the blank line
   under a heading or into a code block is a plain edit. After a structural
   edit the next plain one is compared with the parse that answered it, so one
   structural edit costs one cache lookup, not one per push until the next run.
   The check is a heuristic on lines, not a parser: what it does not look at (a
   list item or a table that the edit starts or ends) keeps the old translation
   of the lines around it until the pause, and the full run then corrects it.
   Within a paragraph that is edited in only some of its lines, the other lines
   keep their translation until the pause;
2. the paragraphs that are translated afterwards are patched into the preview as
   they finish (about every 150 ms at most);
3. the finished document goes out last.

Every push bumps a generation counter of the room it goes to. A result of an
older generation (fast edits, or, with `browser.behavior = "reuse"`, a switch to
another buffer: the one preview tab is one room for every document) is dropped
and its run is cancelled, so one document's translation is never shown for
another. Wiping the buffer (or removing the option from the config) stops its run
the same way.

**When it translates** (`browser.display_lang_trigger`; never per keystroke):

| Trigger | The engine is asked |
| --- | --- |
| `"idle"` (default) | `browser.display_lang_debounce_ms` (800) after the last edit, on save, on a buffer switch, at start |
| `"save"` | on `:write`, on a buffer switch, at start |
| `"manual"` | only on `:MDView lang <code>` and `:MDView lang refresh` |

**When it cannot.** language.nvim missing, the engine unusable (for an `ai`
engine that is not usable, language.nvim reports it instead of using another
third party), a request that fails, a result with the wrong line count: the
original stays visible, the problem is reported **once**, never an empty or half
document. A paragraph that fails stays German while the rest is English.

**State in the browser.** A small badge in the corner (`Translating to en via
google … 3/12`, `Translated to en`, `Original, translation failed: ...`) says
that the text is a translation and how far it is. It rides the existing control
message (`displayLang`); a relay or a client from before this feature simply
ignores it. `:checkhealth mdview` lists language.nvim, the engine and whether it
can work (a key it needs is set); the key itself is never printed.

**Reverse paths.** Ticking a task checkbox still works: the browser names the
line, mdview flips only the marker in the real line of the real buffer, and the
next push translates it again. Text-field sync (writing an edited `<input>` or
`<textarea>` back) is **off** while the preview shows a transformed text: what
the browser sends belongs to the translation, not to the buffer.

**The generic hook.** `display_lang` is the built-in user of a hook you can use
yourself:

```lua
require("mdview").setup({ browser = {
  transform = function(lines, ctx, cb)
    -- ctx: path, bufnr, target, display_lang, reason, final
    cb(my_lines) -- exactly #lines lines; may be called later
  end,
} })
```

`cb` may run later (or never: the previous text stays). A result of another
length, or with a line that itself contains a line break, is dropped and
reported once. While the hook runs, the lines that did not change since its last
result show that result, the edited ones are original. With both set, the language runs first and
the hook sees its output (also the cache-only first text and the patches:
`ctx.final` tells them apart).

**Several languages at once.** The original stays in Neovim (and in the first tab); `:MDView lang open es` opens
one more browser tab that shows the same document in Spanish, `:MDView lang open it` another in Italian, and every
buffer the preview follows is translated for each of them. `:MDView lang tabs` lists them with their state,
`:MDView lang close es|all` forgets them (the browser tab itself is closed by hand). Each tab has a room of its own
on the relay (the key of the preview room plus `#<code>`), its own translation, cache and badge, so the text of one
language is never shown in the tab of another; the scroll position, the cursor, the fence highlighting and the live
controls (zoom, overlays, ...) are repeated into those rooms. The tabs are read only: a checkbox or an edit in them
is not written back. They need `browser.behavior = "reuse"` (the preview follows one room) and language.nvim, and
every language is translated once per document, so more languages mean more requests to the engine: opening a tab
says which engine gets the text for that language (once per language and session), and `browser.display_lang_max_tabs`
(default 3) limits how many tabs there can be. A language that fails (the engine says no) shows the original in its
tab with the state `failed`; the other tabs are not affected. `:checkhealth mdview` lists the tabs with their state.

**Not supported (by design).**

- Standalone mode (`:MDView standalone`): the relay reads the file itself, so
  there is no Lua side that could translate it. The command refuses while
  `display_lang` or `transform` is set and says how to proceed.
- Column-exact mirrors in the translated text (selection mirror, spotlight
  matches): only whole lines keep their meaning.
- The in-editor preview tab (`:MDView preview-tab`) shows the buffer text; it is
  not translated.
- A pinned preview (`:MDView pin`) holds the document as it is; turn the pin off
  to translate it.

- **Module:** `lua/mdview/core/display.lua`, `lua/mdview/core/lang_rooms.lua` (the tabs of other languages), `lua/mdview/core/mirror.lua` (`lines_async`), `lua/mdview/bindings/usrcmds/lang.lua`; the badge in `src/client/render/langStatus.ts`
- **Usercmds:** `:MDView lang` (`open <code>`, `close <code>|all`, `tabs`)
- **Config:** `browser.display_lang` (default `nil` = off), `browser.display_lang_trigger` (`"idle"`), `browser.display_lang_debounce_ms` (`800`), `browser.display_lang_source`, `browser.display_lang_engine`, `browser.transform`

## Standalone preview (outlives Neovim)

`:MDView standalone [file] [--no-browser]` hands the file to the relay
binary's own `--watch` mode and steps out of the chain entirely: the relay
polls the file on disk (~4×/s) and pushes changes straight to the browser, so
the preview survives `:qa`. The trade-off is everything that requires knowing
where a cursor is — no unsaved-buffer push (it previews the file *as saved*),
no scroll sync, no cursor marker. Runs on `server_port + 100` by default so it
can sit alongside a normal `:MDView start` session. Needs a relay built with
`--watch` support (v0.3.0+); `:MDView standalone` probes the binary first and
refuses to start rather than spawning a process that silently can't do the
job.

- **Module:** `lua/mdview/bindings/usrcmds/standalone.lua`, `native/server/internal/source/watch.go`
- **Usercmds:** `:MDView standalone` — see [standalone.md](../standalone.md)
- **Config:** `standalone.binary_path` (default `nil`: a build inside the checkout if there is one, else the installed binary)

## Terminal-launched standalone preview

`scripts/mdview-bg.sh`/`.ps1` run a throwaway headless Neovim just long enough
to fire `:MDView standalone`, which spawns the relay and detaches it, then
quit — nothing Neovim-related stays resident. Lets a shell alias like
`mdview-bg some.md` work as a general "render this Markdown" command with no
editor in the loop at all.

- **Module:** `scripts/mdview-bg.sh`, `scripts/mdview-bg.ps1`
- **Config:** environment variables `MDVIEW_PATH`, `LIB_NVIM_PATH`, `MDVIEW_STANDALONE_BIN`, `NVIM`

## In-editor preview tab (no browser, no server)

`:MDView preview-tab` renders the buffer as a read-only, Treesitter-highlighted
mirror in its own Neovim tab (falling back to `syntax=markdown` if the parser
isn't installed) — no relay, no WebSocket, no WASM render pipeline at all.
It's a quick structural read, not a full preview: no CSS, no theming, no
rendered tables. Fully decoupled from `:MDView start`/`stop` — it runs its own
`TextChanged`/`TextChangedI`/`BufWritePost` autocommands in a separate augroup
(`MdviewPreviewTabSync`) with its own lifecycle. If `open_preview_tab` is set,
`:MDView start` opens this instead of the browser (the relay/WASM pipeline
still runs in the background, so `:MDView open` can still bring up the
browser later). The server takes a moment to start: if you have gone to
another window or are typing by then, the tab opens without taking the focus.

- **Module:** `lua/mdview/adapter/preview_tab.lua`, `lua/mdview/bindings/autocmds/preview_tab_sync.lua`
- **Usercmds:** `:MDView preview-tab`
- **Config:** `open_preview_tab` (default `false`)

## Per-document rooms

The relay knows nothing about files or buffers — only "here is text for room
K, fan it out." Broadcasting a document update only reaches browser tabs
joined to that document's key, so multiple open files (or the same file
opened in two tabs) never cross-contaminate each other's preview. Both real
producers of preview content (a live Neovim buffer, or standalone mode's file
watcher) converge on the same `Registry.Broadcast` call — standalone mode is
the same preview machinery with a different producer, not a second
implementation.

- **Module:** `native/server/internal/relay/registry.go`

## Copy as rich text or plain text

The **Copy** button at the bottom left, or a right-click on the document, offers
*Copy as rich text* and *Copy as plain text*. With a selection the selection is
copied, otherwise the whole document. Rich text puts HTML and plain text on the
clipboard, so a ticket field or a mail keeps headings, lists, links, tables and
code; plain text keeps the line breaks and appends link targets.

`Ctrl+C` and the browser's own *Copy* on a selection put the same content on the
clipboard.

Left out of the copy: private blocks that are still blurred, the cursor and
selection markers, highlighter colors, and local images (their `alt` text stays,
because the image URL only works in this session). Shift + right-click, or a
right-click on a link, image or field, opens the browser's own menu.

- **Modules:** `src/client/render/copyDoc.ts` (content), `src/client/render/copyMenu.ts` (button, menu, clipboard)

### Open in a new Neovim buffer

The Copy menu also has *Open in a new Neovim buffer* and *Open in a new
Neovim tab*: Neovim puts the source lines of the selection, or with nothing
selected the whole document, into a new buffer and shows it in the current
window (the buffer that was there stays, hidden, as with `:enew`), or in a tab
of its own. It holds Markdown (the lines of
the buffer, not the rendered text); a selection takes whole lines, those of
the blocks and text runs it touches.

The new buffer is named next to the source, `<name>-copy.md` (then
`-copy-2.md`, ...), a name that is neither a file nor another buffer, so the
preview follows it like any document. It is not written until you `:w` it.
The item needs `experimental.click_navigate` (the request travels the same
way as a click on a link); while Neovim is not in Normal mode it opens
nothing, and the page says so.

- **Modules:** `src/client/render/newBuffer.ts`, `lua/mdview/core/new_buffer.lua`

## Source view

The **Rendered | Source** switch at the bottom left, `Alt+Shift+S`, or
`:MDView source [on|off|toggle]` shows the Markdown as it is written instead of
the rendered document. Lines are numbered, long lines wrap (the **Wrap** button
switches that off), and live edits, the cursor marker and scroll sync keep
working. Switching keeps the line at the top of the page. The choice is kept per
tab until the session ends, across a reload.

Selecting and copying in this view gives the Markdown itself; the line numbers
are never part of it. The content of ` ```private ` blocks (and of raw HTML
marked `data-private`, there including everything after it) is blurred like in
the rendered view, left out of a copy while blurred, and revealed by a click or
by `:MDView reveal`.

Block editing and link clicks belong to the rendered view; the switch waits
while a block editor is open. For files that are not Markdown there is no
switch.

- **Modules:** `src/client/render/sourceView.ts` (lines, copy), `src/client/render/viewSwitch.ts` (switch, position),
  `private_line_ranges` in `native/wasm-render/src/lib.rs`
- **Command:** `lua/mdview/bindings/usrcmds/source.lua`

## Link hover previews

Hover a link in the preview tab and a small popup shows what it points at —
the browser counterpart to markdown.nvim's in-editor hover, so both surfaces
answer the same question the same way.

| Target | Popup shows |
| --- | --- |
| Image | The picture, via the existing `/asset` route |
| Markdown / text (`.md`, `.markdown`, `.mdx`, `.txt`) | Its first lines, via `/preview` |
| PDF | Name only — see below |
| URL | Host, path and decoded query, parsed locally |
| In-page anchor | The target heading and its first paragraphs, read from the rendered DOM. Repeated headings are numbered as on GitHub (`#setup-1` is the second "Setup"), headings in block quotes and list items count too |
| Missing target | "target not found" |

Disable it per session by appending `?hover=0` to the preview URL.

**URLs are never fetched.** The popup parses the URL and shows its parts; it
does not request the page. A hover that issued requests would disclose every
link you brush past to its host — the same reasoning as markdown.nvim's
`hover.url.fetch`, which is off by default for exactly this.

**PDFs show a name only.** Rendering a page needs `pdfport.render_page`,
which lives in Neovim, and the browser has no direct channel to it — only
the 250 ms polling bridge. A round trip through it plus rasterization is
about a second, and the resulting PNG lands in a temp directory that
`/asset` deliberately cannot serve. Pre-rendering referenced PDFs at doc-push
time, next to the document, would solve it properly. The in-editor
hover in markdown.nvim does render the page, because there pdfport is in the
same process.

- **Modules:** `src/client/render/linkHover.ts`, `native/server/main.go` (`handlePreview`)
- **Route:** `GET /preview?key=…&path=…&token=…`

### The `/preview` route

Same security model as `/asset`, deliberately: token check, `key` resolving
to a directory recorded by the trusted Neovim process (never client input),
the client-supplied `path` clamped to that directory, and an extension
allowlist. On top of those it caps bytes read (64 KiB) and lines returned
(40), because unlike an image this response is text the client renders.

Its allowlist is **its own, narrower one** rather than a reuse of `/asset`'s:
`/asset` serves bytes a browser renders as a picture, `/preview` hands back
file *contents*. Source files (`.lua`, `.ts`, `.json`, …) are excluded on
purpose, so a bug in the containment check cannot become "the browser tab
can read any code next to the document". Covered by
`native/server/preview_test.go`.
