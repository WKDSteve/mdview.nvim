# Machinery

What has no command of its own but affects every change: caches, throttling,
the diff transport, the document model, lifecycle. This is the theme file for
everything that does not have a page of its own — the four topics listed
beside it in [`README.md`](README.md) do.

## The readiness cache in `ws_client`

`live_push` wraps **every** `TextChanged` in a `wait_ready`. Without a cache
that would mean one `/health` request per keystroke. `M._ready` remembers a server
once it has been seen healthy; `M.reset_ready()` drops that on stop/respawn.

Until then, every caller joins **one** health poll (a list of waiters, each with
its own timeout), and that poll asks nothing before the relay has announced its
port: the runner clears `vim.g.mdview_server_port` when it spawns a relay and
sets it from the relay's first line. A guess at the default port 43219 used to
reach a closed port (a refused connect costs ~2 s on Windows) or
another instance's relay. The inbound poll waits the same way.

Every request to the relay names `127.0.0.1` (`adapter/relay_url.lua`): with
`localhost` curl tries `::1` first, ~200 ms per request on Windows. The requests
that must finish before the caller goes on (`/close`, `/detach`, the shared
`/attach` probe, the `/health` line of `:checkhealth` and `:MDView diagnose`)
use a plain loopback connection (`adapter/relay_http.lua`) instead of a curl
process, whose start alone blocks the editor for 150-450 ms on Windows.

The pushes (`/update`, `/diff`, `/control`, `/spans`, `/scroll`, `/keys`, …)
use such a connection too, without waiting for the answer. Measured on Windows
over 600 pushes of 10 KB: a `curl` process per push held the editor for 5.7 ms
in the median and for more than 50 ms in 30 of them (maximum 264 ms), the
connection for 0.7 ms (maximum 8.9 ms).

So do the polls: the browser-to-Neovim poll (every 250 ms), the shared relay's
heartbeat, `/health` while the relay starts and the tab query. Over 400
requests, starting a `curl` job held the editor for 6.6 ms in the median,
189 ms at p95 and 492 ms at p99, the connection for 0.25 ms (p99 0.9 ms).
`curl` is left for downloads only.

- **Module:** `lua/mdview/adapter/ws_client.lua` (`wait_ready`, `reset_ready`, `_ready`)
- **Why:** the missing `cb(true)` is what made the need for a cache visible in
  the first place.

## Trailing throttle for live pushes

Every push sends the buffer to the relay. Fast edits collapse into **one trailing**
push rather than one per keystroke.

Important, and easy to get wrong: unlike the scroll-sync throttle, which simply
drops a ping, **nothing may be discarded** here — a swallowed push leaves a
preview permanently out of step with the buffer. So a push inside the throttle
window is *deferred*, not dropped.

- **Module:** `lua/mdview/bindings/autocmds/live_push.lua` (`pending_timer`, `cancel_pending`)
- **Config:** `live_push_throttle_ms`; `BufWritePost` is never throttled.

## Ordered lanes per room

Two POSTs sent a few milliseconds apart go over connections of their own and can
be handled in either order. For a
room's content that could leave an older text as the relay's last payload, for
`/control` a stale `{"selection":false}` could land after the new selection.
So the content posts of one room (`/update` and `/diff`) share one lane, and its
`/control` posts another: at most one POST in flight per lane, the rest
queued in order. A queued full text is replaced by a newer one (a burst costs
the post in flight plus the newest), a queued selection by a newer selection;
other controls are partial and all go out. `/spans` (stored and replayed to
joining tabs) and `/scroll` have a lane each, where a queued payload is replaced
by a newer one; `/doc` (browser history) has a lane where every switch goes out
in order. A POST that gets no answer frees its lane after `LANE_STALL_MS` (5 s).

- **Module:** `lua/mdview/adapter/ws_client.lua` (`lane_post`, `reset_lanes`)

## Line-diff transport (experimental)

Instead of the whole buffer, a line-edit description can be transmitted. Full
snapshots stay the normal path; the diff path is opt-in.

- **Module:** `lua/mdview/utils/line_diff.lua`, `utils/diff.lua`,
  `utils/diff_granular.lua`; client: `src/client/render/diffDoc.ts`
- **Config:** `experimental.line_diff` (off by default)
- **Careful:** a diff applied to a different base state than the client holds
  renders nonsense — hence the envelope with its resync path.

## Plain-text preview for non-Markdown files

With `any_file`, `mdview.config.merge()` widens `ft_pattern` to
`{"*"}`, so Neovim's glob layer fires for every named buffer.
`helper/previewable.lua` is the actual gate after that (empty buftype, named,
not binary, not mdview's own log buffer); without `any_file` it
additionally requires `filetype == "markdown"/"md"`. Picture files and
[generated views](../generated-views.md) pass either way. The client does
not put a non-Markdown file through the WASM renderer, but renders it as a
single code block coloured by file extension — the same
`<pre><code class="language-x">` shape comrak produces for fences, themed for
free through `_base.css` and highlighted for free by the existing hljs/shiki
dispatcher.

- **Module:** `lua/mdview/helper/previewable.lua`; client:
  `src/client/render/fileKind.ts`, `src/client/highlight/languageForPath.ts`,
  `src/client/render/plainText.ts`
- **Config:** `any_file` (off by default; `experimental.any_file` is a
  deprecated alias). Shipped 2026-08-30 after the five-case release check in
  `TESTS/CHECK.md` passed in a real Neovim.
- **Careful:** no `data-sourcepos` for these files — scroll sync falls back to
  the existing proportional estimate (see `main.ts`'s `applyScrollPing`
  fallback), and the cursor line bar does not appear. Line-exact parity with
  Markdown is a possible follow-up.

## The document model in the client

One shared model instead of three separate parsers: top-level blocks carrying
`data-sourcepos` (comrak's source map), and from those the heading outline and
the line-to-block mapping.

Used by the **TOC overlay**, **scroll sync** and the **cursor marker**. It
works off `H1`–`H6` tags, **not** off `id` attributes — the WASM renderer
emits none.

**Link hover** resolves anchors off the same tags but not off this model: an
anchor can point at a heading inside a block quote or list item, which the
top-level outline leaves out. `linkHover.ts` (`headingAnchors`,
`resolveAnchor`) slugs every heading and numbers repeated slugs the way GitHub,
markdown.nvim and language.nvim do (`setup`, `setup-1`, `setup-2`); a heading
whose own slug is the link target wins over a numbered one.

- **Module:** `src/client/render/docModel.ts` (`topLevelBlocks`, `headings`, `governingHeading`)

## Transport abstraction

WebSocket and WebTransport behind one interface; the factory picks.
WebSocketStream was evaluated and rejected (small text updates, no throughput
problem).

- **Module:** `src/client/transport/` (`transport.interface.ts`, `transportFactory.ts`, `websocket.transport.ts`, `webtransport.transport.ts`)

## Per-document rooms in the relay

The relay knows about neither files nor buffers — only "here is text for room
K, fan it out". Several open files therefore cannot contaminate each other.
Live buffers and the standalone file watcher both end up in the same
`Broadcast`.

- **Module:** `native/server/internal/relay/registry.go`, `internal/source/watch.go`

## Two stored payloads per room

A room remembers its content (`LastPayload`, written by `Broadcast`) and, since
`browser.highlighter = "nvim"`, its fence highlighting (`LastSpans`, written by
`BroadcastSpans`). A joining connection is seeded with both, **content first** —
the client paints spans onto a rendered document, so the other order would find
nothing to paint. Then the global spotlight state, if any (see below).

The join and the seeding are one step, `Registry.JoinAndSeed`: the connection is
registered and the three stored states are read under one lock, and the
connection's own write lock is held until the seed has been sent. A broadcast
that arrives in between waits for it, so a joining tab can never receive a
fresh update and then an older seed on top of it (the window a separate `Join`
followed by `LastPayload` used to leave). `/ws` and the WebTransport route both
use it, so both are seeded alike.

Stored, not ephemeral, and that distinction matters: the sidecar
channels `/scroll` and `/control` carry a passing event that the next one
supersedes, so seeding a late joiner with it would be wrong. Fence highlighting
describes the *current* document, exactly like the content does. A reloaded tab
would otherwise sit there unhighlighted until the next edit happened to arrive.
`/doc` is stored for the same reason (the name of the shown document, which a tab
that follows the active buffer renders by) and replayed right after the content.

- **Module:** `native/server/internal/relay/registry.go` (`Broadcast`,
  `BroadcastSpans`, `LastPayload`, `LastSpans`, `JoinAndSeed`),
  `native/server/main.go` (`handleSpans`, `handleWS`), `native/server/webtransport.go`

## The polling bridge, browser → Neovim

Neovim has no WebSocket client, and the relay stays a dumb byte forwarder. For
the return direction (checkbox ticks, field and block edits, link clicks,
reverse scroll) Neovim polls the relay every 250 ms with **one** request,
`GET /events`, which empties every queue at once; the timer runs only while at
least one of those features is on. The single routes (`/nav`, `/toggle`,
`/field`, `/edit`, `/scrollback`) stay: a plugin newer than the relay (no
`/events` yet) falls back to them by itself.

The answer also says how many preview tabs are connected (`tabs`). Only a tab
queues anything, so with none the poll runs once a second instead of every
tick; a relay that does not send the field is asked every tick as before.

Those 250 ms are why some browser-side features do not make sense (PDF page
rendering in the hover, for instance).

- **Module:** `lua/mdview/adapter/inbound_poll.lua`; server: `events.go`, `relay/nav.go`, `relay/scrollbox.go`

## Settings from the page

What [all controls in the browser](PREVIEW.md#all-controls-in-the-browser) use.
`core/settings.lua` holds one list of settings and one of actions. The page
asks over `/nav`, so the relay needs no new route:

| Request | Effect |
|---|---|
| `mdview-set:list` | send the lists; this tab gets every later change, also one made by a `:MDView` command |
| `mdview-set:<id>=<value>` | change one setting |
| `mdview-set:reset:<id>` | back to what `setup()` (or the default) says |
| `mdview-run:<id>[=<arg>]` | run an action |

The answer is the control field `settings`: every setting with its group, kind,
allowed values, current value, whether `setup()` names it (`fromConfig`) and
whether it differs from that (`changed`). `core/remember.lua` keeps a change for
the next session, unless `setup()` names the option; those go back when the
session ends. A
refused one sends the lists again, so a control that moved goes back. What the
page may not do is in [SECURITY.md](SECURITY.md#what-the-page-may-change).

`theme`, `highlighter`, `externalLinks`, `linkClick`, `syncCheckboxes` and
`syncFields` are control fields too: a tab used to read them from its URL only.
It keeps a change across a reload (`liveParams.ts`, per tab and session).

With every browser-to-Neovim feature off in `setup()` nothing is polled, and
the page cannot ask either.

- **Module:** `lua/mdview/core/settings.lua`, `lua/mdview/config/init.lua` (`is_set`, `initial_value`),
  `src/client/render/settings.ts`, `src/client/render/liveParams.ts`, `src/client/themes/theme.ts`

## Autocommand lifecycle

Autocommands have a real attach/detach lifecycle; user commands do **not** —
they are registered once at `setup()` and never torn down. The reason: a
`:MDViewStop` that deleted its own commands along the way was a real bug.

A session's autocommands live in one augroup (`MdviewAutocmds`); stopping
deletes the group, which takes every autocmd with it. The reload watcher has a
group of its own (`MdviewAutoReload`) that the teardown stops too. There is no
separate list of autocmd ids to keep in step.

- **Module:** `lua/mdview/bindings/autocmds/init.lua`

## Session and process state

A running server is reused; token rotation happens only on an actual spawn.
Restarting with a rotated token against an old process otherwise produced
silent 403s (curl exits 0 on HTTP errors).

- **Module:** `lua/mdview/core/session.lua`, `core/state.lua`, `adapter/server_args.lua`

## Test layers

Four suites, one per language: `vitest` (client, jsdom), `go test` (relay,
including the security boundaries of `/asset` and `/preview`), `cargo test`
(renderer/sanitizer), and Lua. `npm run test:all` runs the first three.

- **Module:** `TESTS/client/`, `native/server/*_test.go`, `native/wasm-render/src/lib.rs` (`#[cfg(test)]`), `TESTS/lua/`
