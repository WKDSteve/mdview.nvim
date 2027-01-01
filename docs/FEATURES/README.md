# mdview.nvim — what exists

The complete catalogue: **everything that is implemented**, not only what a
user operates directly. The machinery underneath — caches, throttling, the
diff transport, lifecycle — is here on equal footing, because working on this
plugin needs that answered just as often as "which command does that".

| Where | What |
| --- | --- |
| **this file** | the full overview, user- *and* developer-facing |
| [`PREVIEW.md`](PREVIEW.md) · [`RENDERING.md`](RENDERING.md) · [`OPERATIONS.md`](OPERATIONS.md) · [`SECURITY.md`](SECURITY.md) | the big topics in detail, in the [`FEATURES_FORMAT`](https://github.com/WKDSteve/docmap.nvim/blob/main/docs/FEATURES_FORMAT.md) schema |
| [`MACHINERY.md`](MACHINERY.md) | everything with no command of its own — caches, throttling, the diff transport, lifecycle |

---

## Architecture in one paragraph

Four languages, clean cuts. **Lua** drives (commands, autocommands, process
lifecycle), a **Go** relay distributes (HTTP endpoints plus
WebSocket/WebTransport fan-out, and knows about neither files nor buffers), a
**Rust/WASM** module renders (Markdown to sanitized HTML, in the browser), and
**TypeScript** wires up the tab. Details in
[`../architecture.md`](../architecture.md).

---

## Preview and synchronisation

In detail in [`PREVIEW.md`](PREVIEW.md).

- **Two-way sync** — the headline feature: the preview is a working surface, not
  a mirror. Neovim drives the browser (text, scroll, cursor, selection,
  highlights), and the browser writes back into the buffer — **block editing**
  of the Markdown source, **checkbox ticks**, **text fields** — as one undo
  step, in order, waiting while you type, and refused (never overwriting)
  when the text changed under the edit. See
  [`PREVIEW.md`](PREVIEW.md#two-way-sync).
- **Live preview in the browser** — buffer text flows through the relay into a
  browser tab and is rendered client-side.
- **Live push on change and on save** — `TextChanged`/`TextChangedI` plus
  `BufWritePost`.
- **A closed document leaves the preview** — the page shows the document in its
  place, else says that none is open. See
  [`PREVIEW.md`](PREVIEW.md#closing-the-document).
- **Scroll sync Neovim → browser**, and **reverse scroll** browser → Neovim.
- **Cursor marker** — Neovim's position, shown in the rendered document.
- **Cursor paragraph highlight** — the whole block the cursor is in (paragraph,
  list, table, code block, quote, heading, frontmatter) is tinted in the
  preview, for reading along. Off by default; `:MDView paragraph` toggles it,
  color from `MdviewCursorParagraph`. See
  [`PREVIEW.md`](PREVIEW.md#cursor-paragraph-highlight).
- **Visual selection mirror** — what you select with `v`/`V`/`CTRL-V` is
  highlighted in the preview, for showing a document to other people. Off
  while you edit; `:MDView selection` toggles it.
- **Source view** — `:MDView source`, a switch in the page or `Alt+Shift+S`
  shows the Markdown with line numbers instead of the rendered document.
- **Spotlight mirror** — spotlight.nvim's whole-file highlights are painted
  into the preview in the same colors, live; a no-op without spotlight.nvim.
  `:MDView spotlight` or `browser.spotlight_sync = false` switches it off.
- **Display language** — the buffer stays German, the preview shows English (or
  another language), translated line for line by language.nvim, patched in as
  paragraphs finish, never half; off by default, `:MDView lang <code>|off`.
  Plus the generic `browser.transform` hook it is built on.
- **Generated views** — another plugin shows a scratch buffer (`nofile`) live
  in the preview with Markdown it renders itself: `mdview.open({ render = … })`
  and `mdview.refresh()`, clicks on relative links go back to the plugin. See
  [`generated-views.md`](../generated-views.md).
- **Document pinning** — `:MDView pin` holds the preview on one document while
  you read around in other buffers, instead of the tab following every buffer
  switch.
- **Zoom**, **pause/resume** of the scroll sync, **overlays** (a floating TOC),
  **breadcrumbs** (the session outline).
- **Click to navigate** — clicking a relative link opens the file in Neovim
  instead of navigating the tab away; Ctrl/Cmd or middle click opens it in a
  preview tab of its own (`browser.link_click`).
- **Click sets the cursor** — a click on text moves the Neovim cursor there;
  off by default, `:MDView clickcursor`.
- **Tab bar** — the Neovim tabs as a bar at the top of the preview; a click
  switches Neovim to that tab; off by default, `:MDView tabbar`. See
  [`PREVIEW.md`](PREVIEW.md#tab-bar).
- **Buffer bar and group bar** — the listed buffers as a bar (`:MDView
  bufferbar`), or each tab with its buffers (`:MDView groupbar`); a click
  switches Neovim there, the × next to a buffer closes it (unsaved changes only
  after a second click); the buffer bar is off by default, the group bar on.
  `Ctrl+←/→` steps to the previous / next buffer of the current tab. Open…
  of the buffer bar, and the explorer and case icons at the start of the
  group bar (`browser.case_dir`), open a file in Neovim from a folder (in the
  current window, a new tab, a split or just as a buffer; Shift keeps the
  list open), and a red × there closes one that is open; two buttons
  switch between Neovim's cwd and the folder of the document. See
  [`PREVIEW.md`](PREVIEW.md#buffer-bar-and-group-bar).
- **Messages by kind** — what Neovim tells the preview (closed, not opened,
  busy) is colored by its kind: green for a success, amber for "not now", red
  for a failure, blue for information. See
  [`PREVIEW.md`](PREVIEW.md#messages-in-the-preview).
- **New buffer from the preview** — *Open in a new Neovim buffer* / *tab* in
  the Copy menu puts the Markdown of the selection (or the whole document) into
  a new buffer in the current window, or in a tab of its own. See
  [`PREVIEW.md`](PREVIEW.md#open-in-a-new-neovim-buffer).
- **Tab reuse** — the next `:MDView start` takes over the tab of the session
  that ended instead of opening a second one.
- **All controls in the browser** — side bars, an outline, a status bar, options
  with a search and a list of all commands (Ctrl+K) around the document, shown
  by a button or `:MDView controls`. See
  [`PREVIEW.md`](PREVIEW.md#all-controls-in-the-browser).
- **Block editing** — click a heading, paragraph, list item, code block or table
  in the preview to edit its source lines; written back to the buffer as one
  undo step (or to the file, standalone). A stale edit is refused. Off by
  default; `:MDView edit` / `edit_blocks`.
- **Link hover preview** — an image, the start of a text file, a parsed URL, an
  anchor's section, or "not found". The counterpart to markdown.nvim's
  in-editor hover.
- **Anchor jump** — a click on an in-page link (`[Setup](#setup)`, a table of
  contents) scrolls the preview to that heading.
- **Standalone preview** — runs without (or beyond) the Neovim instance, and
  can be started from a terminal.
- **In-editor preview tab** — `:MDView preview-tab`, with no relay and no
  browser at all.
- **Shared relay** — opt-in: one relay and one preview tab for every Neovim
  instance; the tab follows the focused one. See
  [`SHARED_RELAY.md`](SHARED_RELAY.md).

## Rendering

In detail in [`RENDERING.md`](RENDERING.md).

- **comrak and ammonia in one WASM call** — rendering and sanitization are
  inseparable; no caller can obtain HTML that bypassed the allowlist.
- **Themes**, loaded lazily — a theme is a CSS file plus a map entry.
- **Code-fence highlighting** via highlight.js or Shiki, applied
  asynchronously after insertion into the DOM — or `nvim`, which paints with
  the colors Neovim is already showing and hands what it cannot colour to
  highlight.js.
- **Private blocks** — a fence with the info string `private` renders blurred,
  revealed by a click or by `:MDView reveal`.
- **Local images** — relative `<img src>` is rewritten onto the `/asset` route.
- **Image display** — inline with a lightbox button, collapsed to the alt text,
  or off (`:MDView images`).
- **Blank-line handling** — blank-line gaps as their own spacers.

## Operating and diagnosing

In detail in [`OPERATIONS.md`](OPERATIONS.md).

- **Installation without a toolchain** — prebuilt artifacts from GitHub
  Releases.
- **`:checkhealth mdview`**, **`:MDView diagnose`** (full report),
  **`:MDView log`** (plugin log), **`:MDView file-log`** (persistent relay
  log), **`:MDView weblogs`** (relay stdout).
- **`lib.nvim` as a hard runtime dependency** — deliberately, rather than a
  tangle of pcall fallbacks.

## Security

In detail in [`SECURITY.md`](SECURITY.md).

- **Loopback-only relay**, with a per-session token and an origin check.
- **Race-free port selection.**
- **WebTransport certificate pinning.**
- **`/asset` and `/preview`** — both bound to the document directory, with a
  traversal check and their own extension allowlist each. `/preview` is the
  stricter of the two, because it returns file *content* rather than bytes the
  browser renders as an image.

---

> **Only theme files live in this folder.** The Features tab's parser reads
> every `##` here as a feature, so the section summaries above — which group
> features rather than being ones — belong in this intro rather than in a theme
> file. As headings in a theme file they were counted as features that do not
> exist.
