![mdview-nvim](assets/icons/mdview-nvim/png/mdview-nvim-128.png)

> **Beta stage — active development.** This repository is past its first shape and in
> active use, but the surface is not frozen: breaking changes are still possible. Pin a
> commit or tag if you depend on it.

# mdview.nvim

```sh
   ##     ## ########  ##     ## #### ######## ##      ##           ##    ## ##     ## #### ##     ##
   ###   ### ##     ## ##     ##  ##  ##       ##  ##  ##           ###   ## ##     ##  ##  ###   ###
   #### #### ##     ## ##     ##  ##  ##       ##  ##  ##           ####  ## ##     ##  ##  #### ####
   ## ### ## ##     ## ##     ##  ##  ######   ##  ##  ##           ## ## ## ##     ##  ##  ## ### ##
   ##     ## ##     ##  ##   ##   ##  ##       ##  ##  ##           ##  ####  ##   ##   ##  ##     ##
   ##     ## ##     ##   ## ##    ##  ##       ##  ##  ##    ###    ##   ###   ## ##    ##  ##     ##
   ##     ## ########     ###    #### ########  ###  ###     ###    ##    ##    ###    #### ##     ##
```

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Neovim](https://img.shields.io/badge/Neovim-0.11%2B-57A143?logo=neovim&logoColor=white)](https://neovim.io)
[![Lua](https://img.shields.io/badge/Lua-5.1%2FLuaJIT-2C2D72?logo=lua&logoColor=white)](https://www.lua.org)
![Status](https://img.shields.io/badge/status-beta-orange)
![Platform](https://img.shields.io/badge/platform-Linux%20%7C%20macOS%20%7C%20Windows-lightgrey)
[![CI](https://github.com/WKDSteve/mdview.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/WKDSteve/mdview.nvim/actions/workflows/ci.yml)
[![wkd](https://img.shields.io/badge/wkd-family-c6ff3d)](https://wkdsteve.github.io/wkd/p/mdview/)

> Part of the [wkd](https://wkdsteve.github.io/wkd/) family — see this plugin's [page](https://wkdsteve.github.io/wkd/p/mdview/) on the site.

A browser-based Markdown preview for Neovim that renders nothing on the server.
Buffer text is streamed to a browser tab and rendered client-side by a
Rust/WASM module with sanitization built in — no toolchain needed to run it.

## It syncs both ways

Most previews are a mirror. This one is a working surface: **what you do in the
editor shows up in the browser, and what you do in the browser lands in the
buffer.**

| Neovim → browser | Browser → Neovim |
| --- | --- |
| text, live on every change and on save | **click a block and edit its Markdown source** (`:MDView edit`) |
| scroll position, cursor and visual selection | **tick a task-list checkbox** |
| spotlight highlights, fence colors, a translated view | **type into a text field** (`<input>` / `<textarea>`) |
| the document you switch to | follow a link to open its document in Neovim; click on text or scroll to move the cursor there (both opt-in) |
| your Neovim tabs, as a bar on top (`:MDView tabbar`) | **click a tab in the bar to switch Neovim to it** |
| your buffers, or each tab with its buffers (`:MDView bufferbar`, `:MDView groupbar`, the group bar on by default) | **click a buffer to switch Neovim to it (or `Ctrl+←/→` for the previous / next one), × to close it, drag it to reorder, the explorer icon (or Open…) to open a file of the cwd or any folder, the case icon for your case folder (`browser.case_dir`), the circular arrows to **sync** every preview with the files on disk (`:MDView refresh`; files changed by another program are picked up by themselves)** |
| the document, from the Copy menu | **open the selection (or all of it) in a new Neovim buffer or tab** |

Edits from the browser are written into the buffer as **one undo step** (`u`
takes one back), or into the file in standalone mode. They wait while you type
in Insert mode instead of cutting into your undo block, arrive in the order they
were made, and are **refused with a message — never overwritten — when the text
changed under them**. It works with several documents and a tab that follows the
active buffer. Details: [Preview](docs/FEATURES/PREVIEW.md#two-way-sync).

---

A ```` ```mermaid ```` block is drawn as a diagram
([details](docs/FEATURES/RENDERING.md#mermaid-diagrams)).

---

## Around it

> **[markdown.nvim](https://github.com/WKDSteve/markdown.nvim)** — the
> editing half: TOC, reference updater, table formatter, heading shifting.
> Because all of those transform buffer text, their edits appear in the live
> preview automatically.
>
> **[color_my_ascii.nvim](https://github.com/WKDSteve/color_my_ascii.nvim)** —
> colors fenced code inside the buffer, and with `browser.highlighter = "nvim"`
> mdview reads those colors back out and paints the browser with them, so both
> sides show the same thing instead of two highlighters guessing the language
> separately. Blocks it does not paint fall through to highlight.js.
>
> **[spotlight.nvim](https://github.com/WKDSteve/spotlight.nvim)** —
> color-marks tokens in the buffer (a customer id, an error code in a log
> analysis). mdview mirrors those whole-file highlights into the preview, in the
> same colors and live, so what you marked is marked in the document you share or
> read back. On by default and a no-op without spotlight.nvim; independent of
> spotlight.nvim's own persistence, so **if a shared screen or a tab left open must
> not show what you marked, switch it off** with `browser.spotlight_sync = false`
> or `:MDView spotlight off` (see
> [Preview](docs/FEATURES/PREVIEW.md#spotlight-mirror)).
>
> **[language.nvim](https://github.com/WKDSteve/language.nvim)** —
> translates Markdown without breaking it. With `browser.display_lang = "en"`
> (or `:MDView lang en`) the buffer stays as it is and the preview shows the
> translation, line for line, painted at once from the cache and completed as
> paragraphs finish. **Off by default**: nothing of your text goes to a
> translation engine unless you switch it on, and the first use names the engine
> (see [Preview](docs/FEATURES/PREVIEW.md#display-language-translated-preview)).
>
> **[docmap.nvim](https://github.com/WKDSteve/docmap.nvim)** —
> holds the ecosystem architecture this plugin is the presentation half of.
>
> The companions are soft: mdview does not depend on them. It looks them up with
> `pcall(require)`, which loads an installed one, and `:checkhealth mdview`
> notes which are present.
> [lib.nvim](https://github.com/WKDSteve/lib.nvim) is the one real plugin
> dependency — see [Requirements](docs/installation.md#requirements).

---

## Documentation

Start with the [documentation index](docs/README.md) — it lists every page and
says what each one answers.

### The Basics

- [Requirements](docs/installation.md#requirements) — Neovim version, required plugins and CLI tools.
- [Installation](docs/installation.md) — plugin-manager variants, and where the relay binary and client bundle come from.
- [Quickstart](docs/quickstart.md) — the first thing to run after installing.

### Reference

- [Configuration](docs/configuration.md) — every `setup()` option and its default.
- [Commands](docs/commands.md) — every `:MDView` subcommand, including what ships with the defaults.
- [Bindings cheatsheet](docs/BINDINGS.md) — commands, autocommands and keymaps at a glance.
- [Generated views](docs/generated-views.md) — the Lua API for other plugins: show a scratch buffer's rendered Markdown live (`mdview.open({ render = … })`, `mdview.refresh()`).
- [Glossary](docs/GLOSSARY.md) — the terms this repository uses.
- [Workflow](docs/WORKFLOW.md) — once a session is running: which controls apply live, which need a restart, what breaks first.

### What it does

- [Features](docs/FEATURES/README.md) — the full catalog, then per-theme depth: [preview](docs/FEATURES/PREVIEW.md), [rendering](docs/FEATURES/RENDERING.md), [operations](docs/FEATURES/OPERATIONS.md), [security](docs/FEATURES/SECURITY.md), and [the machinery underneath](docs/FEATURES/MACHINERY.md).
- [Standalone](docs/standalone.md) — a preview that outlives `:qa`, and the local app: mdview in the browser with no Neovim at all.
- [Companion plugins](docs/companion-plugins.md) — which optional plugins pair with the live preview, and what each adds.

### Under the hood

- [Architecture](docs/architecture.md) — which component is written in which language, and how they talk.
- [Health check](docs/health.md) — what `:checkhealth mdview` reports, section by section.

### Working on it

- [Contributing](docs/CONTRIBUTING.md) — ground rules, the four-language layout, and how to change a component.
- [Development](docs/development.md) — building from source and running the four test suites.
- [Relay testing](docs/relay-testing.md) — driving the Go relay's endpoints by hand to pin a failure to one hop.
- [Diff harness](docs/diff-harness.md) — benchmarking and verifying the experimental line-diff transport.
- [Ecosystem architecture](https://github.com/WKDSteve/docmap.nvim/blob/main/docs/ECOSYSTEM.md) — how docs, static analysis and runtime split across `lib.nvim`, `docmap.nvim`, `runtime-analysis.nvim` and mdview.nvim.
- [Feedback](https://github.com/WKDSteve/mdview.nvim/issues) — bugs, feature requests and usage questions; broader discussion in [Discussions](https://github.com/WKDSteve/mdview.nvim/discussions).

`:help mdview` is the same reference inside the editor.

---

## License

MIT — see [LICENSE](LICENSE).

<!-- connections:begin (written by the app-icons tool of the workshop; change integrations.json there, not this block) -->
## Connections

![mdview.nvim: what it uses and what uses it](assets/graphs/mdview.nvim.png)

**Uses**

- [color_my_ascii.nvim](https://github.com/WKDSteve/color_my_ascii.nvim): mdview.nvim asks color_my_ascii.nvim which fences to color in the preview (`color_my_ascii.fences`). ([picture](assets/graphs/pair/mdview.nvim--color_my_ascii.nvim.png))
- [language.nvim](https://github.com/WKDSteve/language.nvim): mdview.nvim translates the preview of a Markdown document with language.nvim (`translate_markdown`) when it is installed. ([picture](assets/graphs/pair/mdview.nvim--language.nvim.png))
- [spotlight.nvim](https://github.com/WKDSteve/spotlight.nvim): mdview.nvim keeps its preview in step with spotlight.nvim by listening to its `SpotlightChanged` event (`spotlight.core.events`). ([picture](assets/graphs/pair/mdview.nvim--spotlight.nvim.png))
- [tasks.nvim](https://github.com/WKDSteve/tasks.nvim): `:MDView view tasks` renders the open tasks of tasks.nvim by area (`tasks_nvim.scan`); the view is offered only when tasks.nvim can be loaded. ([picture](assets/graphs/pair/mdview.nvim--tasks.nvim.png))
- [testing.nvim](https://github.com/WKDSteve/testing.nvim): `:MDView view testing` renders the last recorded test run of the working directory from the state of testing.nvim (`testing.state`); the view is offered only when testing.nvim can be loaded. ([picture](assets/graphs/pair/mdview.nvim--testing.nvim.png))
- [ui.nvim](https://github.com/WKDSteve/ui.nvim): mdview.nvim shows the keys you press in a recorded preview through the key capture of ui.nvim (`ui.screenkey.subscribe`), and says what is missing without it. ([picture](assets/graphs/pair/mdview.nvim--ui.nvim.png))
- [lib.nvim](https://github.com/WKDSteve/lib.nvim): the shared base of the plugins.

**Used by**

- [docmap.nvim](https://github.com/WKDSteve/docmap.nvim): docmap.nvim publishes its overview as Markdown to a running preview of mdview.nvim (`mdview.adapter.ws_client`). ([picture](assets/graphs/pair/docmap.nvim--mdview.nvim.png))
- [filetree.nvim](https://github.com/WKDSteve/filetree.nvim): filetree.nvim opens a Markdown file in the preview of mdview.nvim (`features.system.mdview_open`). ([picture](assets/graphs/pair/filetree.nvim--mdview.nvim.png))
- [markdown.nvim](https://github.com/WKDSteve/markdown.nvim): markdown.nvim offers `:Markdown preview` and `:Markdown mdview` when mdview.nvim is installed. ([picture](assets/graphs/pair/markdown.nvim--mdview.nvim.png))
- [pickers.nvim](https://github.com/WKDSteve/pickers.nvim): The right-click menu of a pickers.nvim result or preview opens a Markdown file in the browser preview of mdview.nvim ("Preview in mdview") when mdview.nvim is installed. ([picture](assets/graphs/pair/pickers.nvim--mdview.nvim.png))
- [runtime-analysis.nvim](https://github.com/WKDSteve/runtime-analysis.nvim): The report styles `auto`, `mdview` and `preview-tab` of runtime-analysis.nvim open the report through mdview.nvim. ([picture](assets/graphs/pair/runtime-analysis.nvim--mdview.nvim.png))
- [tasks.nvim](https://github.com/WKDSteve/tasks.nvim): tasks.nvim offers `:Tasks preview` and `--to=mdview` when mdview.nvim is installed. ([picture](assets/graphs/pair/tasks.nvim--mdview.nvim.png))
- [testing.nvim](https://github.com/WKDSteve/testing.nvim): The browser steps of a test sheet borrow `playwright-core` from the `node_modules` of a sibling mdview.nvim checkout when the project has none. ([picture](assets/graphs/pair/testing.nvim--mdview.nvim.png))
<!-- connections:end -->
