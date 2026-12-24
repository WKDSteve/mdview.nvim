# Checks that stay with a person

Most of what stood here is run by test sheets now (second table). This list is
only what a machine cannot say: how something looks or feels, and what a real
browser, window manager or operating system does. One line each, with the
reason.

| What to do | What to see | Why by hand |
|---|---|---|
| `:MDView start` with the default browser, on each OS you release for | one tab comes up with the document and follows typing; the focus goes back to Neovim (`browser.focus = "nvim"`); on Linux the shim for lib.nvim holds | the browser and the window manager decide this; the opener of Windows and macOS cannot be replaced by a stand-in |
| `:MDView stop`, and quitting Neovim | the tab closes | a browser may refuse to close a tab; the sheets see only the request |
| `experimental.reverse_scroll`: scroll in the browser | the lag feels right; if not, `transport.inbound_poll_ms` is the dial | a judgement |
| `any_file` with `TESTS/any_file/sample.lua`: scroll through the buffer | the page follows in proportion, and the lag feels right | a judgement |
| `:Spotlight toggle` on a token that is in a paragraph, in `inline code`, in a fenced block and in a table | the colors look as in Neovim and are readable; the switch does not flicker | a judgement on a real screen |
| The keycast pill on a projector or in a recording | size, contrast and position are right | a judgement |
| `browser.keycast.scope = "insert_protected"` in a terminal: `:confirm bdelete` of a modified buffer | the answer is not shown | a headless editor never hands those keys to `vim.on_key`, so a sheet would always pass |
| `experimental.webtransport` with a browser that has it | the preview works, over HTTP/3 or on the WebSocket | HTTP/3 needs a real browser and the real relay |
| `:MDView standalone` on a saved file | a tab in the default browser; it follows saves and stays after `:qa` | the relay itself opens the browser |
| Two Neovim instances with `shared_relay.enabled` | the second start opens no tab; the focused instance is the one shown; the tab closes after both quit | focus events of two real terminals |
| First start without a local build (`mdview.install`) | relay and client are downloaded and verified | needs the network; a sheet must never fetch a release |

The sheets with a picture carry their own judgement lines (`judge` in
`TESTS/sheets/*.sheet.lua`: preview, cursor band, nvim highlighter, spotlight
mirror); `testing sheets step <id>` shows them one by one.

## What the sheets took over

"Page" is the half the browser draws, with the test that covers it.

| Was checked by hand | Sheet | Page |
|---|---|---|
| `browser.behavior`: `reuse`, `new_tab`, `manual` with two files | `mdview.behavior` | - |
| `click_navigate`: a relative link opens the file, the preview follows; a missing file | `mdview.from-page` | `TESTS/client/clickNav*.test.ts` |
| `reverse_scroll`: the cursor follows the page; a click sets the cursor; a saved block | `mdview.from-page` | `TESTS/client/` (scrollSync, clickCursor, blockEdit) |
| `webtransport`: relay flag, URL, the preview on the WebSocket | `mdview.webtransport` | `TESTS/client/transportFactory.test.ts` |
| `:MDView start` on Linux up to `xdg-open`; `:MDView write` without a session | `mdview.open-default` | - |
| `any_file` 1 to 4: open, scroll, breadcrumbs and export, terminal/help/quickfix/log left out | `mdview.any-file` | `TESTS/client/` (languageForPath, fileKind) |
| `any_file` 5: the flag off | `mdview.any-file-off` | `mdview.cursor-band-page` |
| Spotlight 1 to 5, 7, 8: toggle on a word and on a part of one, edit, `clear`, `sets switch`, colorscheme, off/on, `spotlight_sync = false`, the cap | `mdview.spotlight-commands`, `mdview.spotlight-mirror` | `TESTS/browser/spotlight_mirror.e2e.mjs` |
| Spotlight 6: reload of the tab | - | `TESTS/browser/spotlight_mirror.e2e.mjs` |
| Spotlight 9: without spotlight.nvim | `mdview.without-spotlight` | - |
| Keycast: password question, secret prompt, terminal | `mdview.keycast-secrets` | `mdview.keycast-page` |
| A taken port, stop and start, a killed relay | `mdview.relay-trouble` | - |
| Quitting Neovim: relay gone, tab told to close | `mdview.quit` | - |
| A relay that never answers, or ends at once | `mdview.relay-silent`, `mdview.relay-exit` | - |

### Which relay a sheet ran with

- `mdview.relay-silent` and `mdview.relay-exit` **always** use the stand-in
  (`TESTS/sheets/relay_standin.mjs`): the real relay does not fail that way on
  demand. They show Neovim's side only.
- `mdview.spotlight-mirror` needs the real relay.
- Every other sheet of the table takes the real relay when this checkout has
  built one (`node scripts/build-go.mjs`) and the stand-in when not. Its
  measure `real relay (1) or stand-in (0)` says which it was, and the spec case
  "answers as the real relay does" is `n/a` where there was none. A run with
  the stand-in proves nothing about the relay.
- `TESTS/nvim/relay_standin_spec.lua` keeps the stand-in to the Go sources:
  routes, methods, token check, status codes.

## Earlier hand runs

- 2026-08-30, `any_file`: all five cases passed in a real Neovim with a real
  tab, and the key left `experimental`. Not judged then: whether the lag of the
  scroll feels right.
