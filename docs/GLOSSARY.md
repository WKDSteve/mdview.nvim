# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in mdview.nvim and where to read
more. How to use the commands is in [commands.md](commands.md).

- [Terms of this plugin](#terms-of-this-plugin)
- [Concepts and architecture](#concepts-and-architecture)
- [Family libraries](#family-libraries)

## Terms of this plugin

| Term | Meaning here | More |
| --- | --- | --- |
| **Preview session** | Everything between `:MDView start` and `:MDView stop`: the relay, the autocommands and the browser tab. | [PREVIEW.md](FEATURES/PREVIEW.md#live-browser-preview) |
| **Two-way sync** / **write-back** | The preview also changes the buffer: block editing, checkbox ticks and text fields are written back as one undo step, and refused if the text there changed meanwhile. | [PREVIEW.md](FEATURES/PREVIEW.md#two-way-sync) |
| **Block editing** | Click a block in the preview to edit its source lines. Off by default; `:MDView edit`. | [PREVIEW.md](FEATURES/PREVIEW.md#block-editing) |
| **Reverse scroll** | Scrolling the preview tab moves the Neovim cursor. Experimental, off by default. | [PREVIEW.md](FEATURES/PREVIEW.md#reverse-scroll-browser--neovim) |
| **Cursor marker** | How the preview shows where the Neovim cursor is: `line` (default), `caret`, `block`, `section` or `off`. | [PREVIEW.md](FEATURES/PREVIEW.md#neovim-cursor-marker) |
| **Spotlight mirror** | The highlights of spotlight.nvim shown in the preview in the same colors. On by default, does nothing without that plugin. | [PREVIEW.md](FEATURES/PREVIEW.md#spotlight-mirror) |
| **Overlay** | An extra layer on the preview that can be switched on and off: `toc` (floating outline), `magnifier`, `keycast`. | [PREVIEW.md](FEATURES/PREVIEW.md#overlays-floating-table-of-contents) |
| **Keycast** | The overlay that shows the keys pressed in Neovim on the preview. Its scope limits which keys; it needs ui.nvim, which supplies the key capture. | [PREVIEW.md](FEATURES/PREVIEW.md#keycast-overlay) |
| **Breadcrumbs** | The record of which documents and sections were visited during a session. | [PREVIEW.md](FEATURES/PREVIEW.md#breadcrumbs-session-outline) |
| **Buffer bar** / **group bar** | Bars at the top of the preview: the listed buffers (off by default), or each Neovim tab with its buffers (on by default). A click switches Neovim there. | [PREVIEW.md](FEATURES/PREVIEW.md#buffer-bar-and-group-bar) |
| **Display language** | The preview shows a translation while the buffer stays as it is. Needs language.nvim; off by default. | [PREVIEW.md](FEATURES/PREVIEW.md#display-language-translated-preview) |
| **Pin** | Holds the preview tab on one document while you work in other buffers. | [PREVIEW.md](FEATURES/PREVIEW.md#document-pinning) |
| **Behavior** (`reuse`, `new_tab`, `manual`) | `browser.behavior`: what the preview does when you switch Markdown buffers. With the default `reuse`, one tab follows the active one. | [configuration.md](configuration.md) |
| **Orphan tab** | The tab left open after a session ended. The next `:MDView start` takes it over instead of opening another. | [PREVIEW.md](FEATURES/PREVIEW.md#reusing-the-tab-of-an-ended-session) |
| **Private block** | A code fence with the info string `private`: shown blurred until you click it or run `:MDView reveal`. It hides on screen only. | [RENDERING.md](FEATURES/RENDERING.md#private-blocks) |
| **Generated view** | A preview of Markdown that a plugin renders from a scratch buffer, not of a file. Built in: `:MDView view tasks` (tasks.nvim) and `view testing` (testing.nvim). | [generated-views.md](generated-views.md) |
| **Standalone** | A preview of the file on disk, served by the relay with no Neovim in between, so it survives `:qa`. | [standalone.md](standalone.md) |
| **Preview tab** (`preview-tab`) | A read-only mirror of the buffer in a Neovim tab, with no relay and no browser. Not the browser preview. | [PREVIEW.md](FEATURES/PREVIEW.md#in-editor-preview-tab-no-browser-no-server) |
| **Shared relay** | Opt-in: one relay and one preview tab for all Neovim instances; the tab follows the focused one. | [SHARED_RELAY.md](FEATURES/SHARED_RELAY.md) |

## Concepts and architecture

| Term | Meaning here | More |
| --- | --- | --- |
| **Relay** (`mdview-server`) | The small Go server on your machine that passes the buffer text to the browser tab. It produces no HTML. | [architecture.md](architecture.md) |
| **Client bundle** / **WASM renderer** | The prebuilt browser side. Markdown becomes HTML in the tab, in a Rust module compiled to WebAssembly. | [architecture.md](architecture.md) |
| **Sanitization** | Rendered HTML passes an allowlist in the same step as rendering; what is not allowed is removed. | [RENDERING.md](FEATURES/RENDERING.md#sanitized-markdown-rendering-comrak--ammonia) |
| **Loopback** / **session token** | The relay listens only on your own machine, and writing to it needs a token made for that session. | [SECURITY.md](FEATURES/SECURITY.md#loopback-only-relay-with-per-session-token-and-origin-checks) |
| **Pinned release** (`install.version`) | The release the relay and client bundle are downloaded from. An older one lacks newer features; `:checkhealth mdview` lists them. | [installation.md](installation.md#features-and-the-release-they-need) |
| **Isolated mode** (`browser.open_mode`) | The preview opens in a separate browser profile that mdview can close, instead of your normal browser. | [configuration.md](configuration.md) |

## Family libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **lib.nvim** | Shared base of the plugins of this family: command layer, notifications, file writes, progress. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
