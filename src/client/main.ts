// The entry of the browser client: loads the WASM renderer, follows the document over the relay's WebSocket and
// renders every message into the page.

/* Client bootstrapping:
   - Loads the Rust/WASM render+sanitize module
   - Connects to the relay's WebSocket for this document (key/token from the URL)
   - Renders every incoming raw-markdown message through WASM and injects the
     result (already sanitized inside the WASM module) into the DOM
   - Scrolls to follow the cursor position when a scroll-sync ping arrives
     (nvim-to-browser half of bidirectional scrolling; see docs/Roadmap/Roadmap.md)
*/

import { createTransport } from './transport/transportFactory';
import { DiffDoc, isEnvelope } from './render/diffDoc';
import {
  isImagePath,
  isMarkdownPath,
  needsRerenderAfterDocChange,
  shownPath,
} from './render/fileKind';
import { imageVersion, renderImageView } from './render/imageView';
import { renderPlainText } from './render/plainText';
import { createMermaidView } from './render/mermaid';
import { applyTheme } from './themes/theme';
import { installClickNav, parseLinkClick, type LinkIntent } from './render/clickNav';
import { pickScrollTarget, fractionInBlock, hasSourcepos } from './render/scrollSync';
import { markExternalLinks, parseExternalLinkMode } from './render/externalLinks';
import { applyLiveParams, writeLiveParam, type LiveParam } from './render/liveParams';
import { resolveLocalImages } from './render/localImages';
import {
  applyImages,
  createLightbox,
  parseImageMode,
  readImageMode,
  writeImageMode,
} from './render/images';
import { installLinkHover } from './render/linkHover';
import { installAnchorJump } from './render/anchorJump';
import { scrollToBlock } from './render/docModel';
import {
  updateCursorMarker,
  parseCursorMarkerMode,
  parseCursorBlink,
  setCursorBlink,
  cursorModeNeedsSourceMap,
} from './render/cursorMarker';
import {
  updateCursorParagraph,
  parseCursorParagraph,
  parseParagraphColor,
  applyParagraphColor,
} from './render/cursorParagraph';
import { updateSelection, parseSelection, type SourceSelection } from './render/selectionMarker';
import { applyBlankLineSpacing, parseBlankLines } from './render/blankLines';
import { applyLangStatus, parseLangStatus } from './render/langStatus';
import { createSpotlightMirror } from './render/spotlightMirror';
import { enableTaskCheckboxes, installTaskToggle } from './render/taskToggle';
import { installFieldSync } from './render/fieldSync';
import {
  BARE_CR_MESSAGE,
  installBlockEdit,
  type BlockEdit,
  type BlockEditor,
} from './render/blockEdit';
import { initToast, showToast } from './render/toast';
import { initBarAnnounce } from './render/barReorder';
import { installBarSwitch } from './render/barSwitch';
import { renderSource } from './render/sourceView';
import { installViewSwitch, type ViewSwitch } from './render/viewSwitch';
import { installBarMenu } from './render/barMenu';
import { installControlsButton } from './render/controlsButton';
import { installCopyMenu } from './render/copyMenu';
import { newBufferHref } from './render/newBuffer';
import {
  initOverlays,
  setOverlay,
  setOverlays,
  notifyCursor as notifyOverlayCursor,
  notifyRender as notifyOverlayRender,
  dispatchOverlayControl,
  parseKeycast,
} from './render/overlays';
import { currentDocument, forgetDocument, installHistory, onDocChange } from './render/history';
import { readEditState, writeEditState } from './render/editState';
import { createRenderGate } from './render/renderGate';
import { createScrollFollower, parseCursorFields } from './render/scrollFollow';
import { copiedPath, helloHref, newTabQuery, splitPath, type AppState } from './render/appState';
import { parseControl, type ControlMessage } from './render/controlMessage';
import { setHref } from './render/settings';
import { WRITE_BACK_MESSAGES, postJson, writeBackUrl } from './render/writeBack';
import { sendToggle } from './render/toggleSend';
import { waitForSession } from './render/orphan';
import { installClickCursor } from './render/clickCursor';
import {
  applyBuffers,
  applyGroups,
  applyTabs,
  tabHref,
  TAB_ACT_NORMAL_HREF,
  TAB_REFRESH_HREF,
} from './render/tabBar';
import { noteInDialog, showFiles, updateOpenFiles, updatePlaces } from './render/filePicker';
import { highlight, parseHighlighter } from './highlight';
import type { AppView } from './app';
import type { Frame } from './frame';
import init, { render_markdown, private_line_ranges } from './wasm-render/mdview_wasm_render.js';

// Tags a WS message as a scroll-position ping ("<line>/<total>") rather than
// document content — must match native/server/main.go's scrollMessagePrefix.
// \x01 is a non-printable control byte that can never appear in typed
// Markdown text, so there's no ambiguity with real content.
const SCROLL_MESSAGE_PREFIX = '\x01';

// Tags a WS message as a "close this tab now" signal — must match
// native/server/main.go's closeMessagePrefix. Sent when the session stops so
// preview tabs opened in the OS default browser (which mdview can't close via a
// process handle) close themselves cooperatively.
const CLOSE_MESSAGE_PREFIX = '\x02';

// Tags a WS message as "the previewed document changed to <path>" — must match
// native/server/main.go's docMessagePrefix. Drives browser Back/Forward.
const DOC_MESSAGE_PREFIX = '\x04';

// Tags a WS message as a live preview-control update (small JSON, e.g.
// {"cursor":"caret"} / {"zoom":1.2}) — must match native/server/main.go's
// controlMessagePrefix. Powers :MDViewCursor / :MDViewZoom without a reload.
const CONTROL_MESSAGE_PREFIX = '\x05';

// Tags a WS message as a fence-highlight payload (JSON: the buffer's own syntax
// colors per fenced code block) — must match native/server/main.go's
// spansMessagePrefix. Powers browser.highlighter = "nvim".
const SPANS_MESSAGE_PREFIX = '\x06';

// Tags a WS message as the spotlight-mirror state (JSON: spotlight.nvim's
// whole-file highlights plus their colors) — must match native/server/main.go's
// spotlightMessagePrefix. The relay keeps the latest one and seeds every
// joining tab with it, so a reload shows the highlights at once.
const SPOTLIGHT_MESSAGE_PREFIX = '\x07';

// Tags a WS message as a keycast batch (JSON: {"text": "<the recent keys>"},
// already formatted in Neovim) — must match native/server/main.go's
// keysMessagePrefix. Ephemeral and sent to every tab; only the keycast
// overlay reads it, and only while it is on.
const KEYS_MESSAGE_PREFIX = '\x08';

function applyScrollPing(container: HTMLElement, message: string): void {
  // Payload: "line/total/viewfrac[/col]". viewfrac (0..1) is where in the browser
  // viewport the cursor line should sit — Neovim sends a small value for "top"
  // mode or its own cursor-in-window fraction for "cursor" (mirror) mode. The
  // optional trailing col (0-based byte) is used by the cursor caret, not here.
  const parts = message.slice(SCROLL_MESSAGE_PREFIX.length).split('/');
  const line = Number(parts[0]);
  const total = Number(parts[1]);
  const viewfrac = Number(parts[2]);
  if (!Number.isFinite(line)) return;

  const target = pickScrollTarget(container, line);
  if (!target) {
    if (!hasSourcepos(container) && Number.isFinite(total) && total > 0) {
      // Fallback for a renderer without sourcepos: proportional estimate.
      const ratio = Math.min(1, Math.max(0, (line - 1) / total));
      container.scrollTop = ratio * (container.scrollHeight - container.clientHeight);
    } else {
      container.scrollTop = 0; // cursor is before the first block
    }
    return;
  }

  // Line-accurate position: the block's top in content coordinates plus the
  // cursor's interpolated fraction through the block's line span; then place
  // that at `viewfrac` of the viewport.
  const rect = target.el.getBoundingClientRect();
  const contRect = container.getBoundingClientRect();
  const blockTopInContent = rect.top - contRect.top + container.scrollTop;
  const targetY = blockTopInContent + fractionInBlock(target, line) * rect.height;
  const vf = Number.isFinite(viewfrac) ? Math.min(1, Math.max(0, viewfrac)) : 0;
  container.scrollTop = targetY - vf * container.clientHeight;
}

async function boot() {
  const params = new URLSearchParams(window.location.search);
  applyLiveParams(params);
  // The local app (?app=1, the relay's --app mode): the relay answers in the
  // place of Neovim, and the controls around the document are always there.
  const isApp = params.get('app') === '1';
  if (isApp) {
    params.set('nav', '1');
    params.set('controls', '1');
    document.body.classList.add('mdview-app');
  }

  // Theme is purely cosmetic — load it fire-and-forget so a slow/failing
  // stylesheet fetch can never block the WASM init or the WebSocket
  // connection (which is what actually renders the document). Awaiting it
  // here previously meant a hung theme import left the page stuck on
  // "mdview loading…" forever.
  const themed = applyTheme(params.get('theme') ?? 'github');

  await init();

  const key = params.get('key');
  const token = params.get('token');

  // Report browser-side diagnostics back to the relay (which prints them to
  // stdout, captured into :MDViewShowWebLogs / :MDViewDiagnose) so problems
  // in the page are visible from Neovim without opening devtools. Best-effort
  // and token-gated; a no-op if key/token are missing.
  const clientLog = (msg: string): void => {
    if (!token) return;
    try {
      void fetch(`/clientlog?token=${encodeURIComponent(token)}`, {
        method: 'POST',
        body: msg,
        keepalive: true,
      });
    } catch {
      /* diagnostics must never throw */
    }
  };

  if (!key || !token) {
    console.error('[mdview] missing key/token in URL; refusing to connect');
    clientLog('missing key/token in URL; refusing to connect');
    return;
  }

  clientLog(`boot: connecting (key=${key}, theme=${params.get('theme') || 'github'})`);

  const scheme = location.protocol === 'https:' ? 'wss' : 'ws';
  const url = `${scheme}://${location.host}/ws?key=${encodeURIComponent(key)}&token=${encodeURIComponent(token)}`;

  // Opt-in WebTransport (HTTP/3). The Lua side adds ?transport=webtransport
  // only when experimental.webtransport is enabled; the factory feature-detects
  // and falls back to WebSocket on any failure, so this never breaks the
  // preview. The WebTransport URL points at an https /wt endpoint (backend is a
  // documented future step — see docs/Roadmap/WebTransportAPI/DESIGN.md).
  const preferWebTransport = params.get('transport') === 'webtransport';
  const webTransportUrl = `https://${location.host}/wt?key=${encodeURIComponent(key)}&token=${encodeURIComponent(token)}`;
  const webTransportCertHash = params.get('wtcerthash') || undefined;

  let transport;
  try {
    transport = await createTransport(url, {
      preferWebTransport,
      webTransportUrl,
      webTransportCertHash,
      log: clientLog,
    });
  } catch (err) {
    console.error('[mdview] transport failed', err);
    clientLog(`transport failed: ${String(err)}`);
    return;
  }
  clientLog('websocket connected');

  const container = document.getElementById('mdview-root');
  let firstRender = true;
  // The live region exists before the first message, so a screen reader announces it.
  initToast();
  initBarAnnounce();

  // Code-fence highlighter chosen per session (?hl= from browser.highlighter).
  // The implementation is lazy-imported inside highlight(), so an unselected
  // highlighter is never loaded.
  let highlighter = parseHighlighter(params.get('hl'));

  // How external links behave (?extlinks= from browser.external_links).
  let externalLinkMode = parseExternalLinkMode(params.get('extlinks'));

  // Neovim cursor marker (?cursor= from browser.cursor_marker). Track the last
  // cursor line/column so the marker can be re-placed after a re-render too.
  // "caret" mode needs the inline source-position spans from the WASM renderer,
  // so it renders with the source map on; "line"/"off" render without it. Both
  // are mutable so :MDViewCursor can change them live (see the control channel).
  let cursorMarkerMode = parseCursorMarkerMode(params.get('cursor'));
  // Block marker blink (?blink= from browser.cursor_blink): steady unless asked for.
  setCursorBlink(parseCursorBlink(params.get('blink')));
  let lastCursorLine = -1;
  let lastCursorCol = -1;

  // Cursor paragraph highlight (?para=1 from browser.cursor_paragraph; :MDView
  // paragraph toggles it live): tints the top-level block the cursor is in.
  // Its color comes from Neovim's MdviewCursorParagraph group (?parabg=), else
  // the theme's own tint.
  let cursorParagraphEnabled = parseCursorParagraph(params.get('para'));
  if (container) applyParagraphColor(container, parseParagraphColor(params.get('parabg')));

  // Mirror of the Neovim visual selection (?sel= from browser.selection_sync;
  // :MDView selection toggles it live). Off unless asked for: while editing,
  // every v/V drag reaching the browser is noise. Kept across renders so the
  // highlight survives the innerHTML swap every keystroke causes.
  let selectionEnabled = params.get('sel') === '1';
  let lastSelection: SourceSelection | null = null;

  // A click on the text moves the Neovim cursor (?clickcursor= from
  // browser.click_sets_cursor; :MDView clickcursor toggles it live).
  let clickCursorEnabled = params.get('clickcursor') === '1';

  // The caret, the selection mirror and click-to-cursor are placed from the
  // renderer's inline source-position spans, so any of them turns the source
  // map on.
  const needsSourceMap = (): boolean =>
    cursorModeNeedsSourceMap(cursorMarkerMode) || selectionEnabled || clickCursorEnabled;
  let wantSourceMap = needsSourceMap();
  // After a click the ping of the moved cursor must not scroll the page away
  // from the place that was just clicked.
  let holdScrollUntil = 0;

  // Show-all-blank-lines mode (?blanklines=1 from browser.preserve_blank_lines;
  // :MDView blanklines toggles it live). Off (CommonMark default: runs of
  // blank lines collapse to one paragraph gap) unless requested.
  let blankLinesEnabled = parseBlankLines(params.get('blanklines'));

  // Images (?images= from browser.images; :MDView images changes it live, and
  // the tab keeps that choice across a reload).
  let imageMode = readImageMode(token, key) ?? parseImageMode(params.get('images'));
  const lightbox = createLightbox();

  // Overlays (?overlays=a,b from browser.overlays; :MDViewOverlay toggles them
  // live). Independent, toggleable layers drawn over the document — see
  // docs/Roadmap/KONZEPT_overlays.md.
  if (container) {
    initOverlays(container);
    for (const name of (params.get('overlays') ?? '').split(',')) {
      const n = name.trim();
      if (n) setOverlay(n, true);
    }
  }

  // Preview zoom (?zoom= from browser.zoom; :MDViewZoom updates it live). Scales
  // #mdview-root's font-size; the stylesheet sizes everything in em, so the whole
  // document scales proportionally.
  const applyZoom = (factor: number): void => {
    if (!container || !Number.isFinite(factor) || factor <= 0) return;
    container.style.fontSize = `${16 * factor}px`;
  };
  {
    const z = Number(params.get('zoom'));
    if (Number.isFinite(z) && z > 0 && z !== 1) applyZoom(z);
  }

  // POST a document path to Neovim's /nav bridge (used by click-to-navigate and
  // by Back/Forward). Neovim resolves relative paths against the source doc and
  // opens absolute paths directly.
  const navigateTo = (target: string, intent: LinkIntent = 'same'): void => {
    if (isApp && intent === 'new') {
      window.open(newTabQuery(params, target), '_blank', 'noopener');
      return;
    }
    const extra = intent === 'new' ? '&intent=new' : '';
    try {
      void fetch(`/nav?token=${encodeURIComponent(token)}&key=${encodeURIComponent(key)}${extra}`, {
        method: 'POST',
        body: target,
        keepalive: true,
      });
    } catch {
      /* navigation is best-effort */
    }
  };

  // What a plain click on a document link does (?linkclick= from browser.link_click).
  let linkClick = parseLinkClick(params.get('linkclick'));

  // Opt-in click-to-navigate: hand relative-link clicks to Neovim via /nav
  // (the Lua side adds ?nav=1 when experimental.click_navigate is on). Neovim
  // opens the target document, which flows back into this tab via the push path.
  if (container && params.get('nav') === '1') {
    installClickNav(
      container,
      (target: string, intent: LinkIntent) => {
        clientLog(`nav (${intent}): ${target}`);
        navigateTo(target, intent);
      },
      () => linkClick,
    );
  }

  // Task-list checkbox sync: ticking a `- [ ]` in the preview POSTs its source
  // line + new state to /toggle, which rewrites the source (standalone) or has
  // Neovim edit the buffer (start mode). The change comes back via the push
  // path, so the box stays as set because the document now agrees. Delegated on
  // container (survives innerHTML swaps); enableTaskCheckboxes runs per render.
  let taskSyncEnabled = params.get('sync') !== '0';
  // (A box that is not enabled sends nothing.)
  if (container) {
    installTaskToggle(container, (line: number, checked: boolean) => {
      clientLog(`toggle: line ${line} -> ${checked ? 'checked' : 'unchecked'}`);
      // Resolves false when nothing was saved: the box goes back to what the
      // source still says, and the person is told, instead of a tick that was
      // never saved.
      return sendToggle(
        fetch,
        { token, key, doc: currentDocument() },
        lastText,
        line,
        checked,
      ).then(result => {
        if (result === 'ok') return true;
        showToast(result === 'bare-cr' ? BARE_CR_MESSAGE : WRITE_BACK_MESSAGES[result]);
        return false;
      });
    });
  }

  // Syncable text fields: editing a `<input name=…>` / `<textarea name=…>` and
  // committing it (blur/Enter) POSTs {name, value} to /field, which rewrites the
  // value in the source (matched by name — raw HTML has no sourcepos). Gated by
  // ?fields (sync_fields); delegated on container so it survives re-renders.
  let fieldSyncEnabled = params.get('fields') !== '0';
  if (container) {
    installFieldSync(container, (name: string, value: string) => {
      if (!fieldSyncEnabled) return;
      clientLog(`field: ${name} (${value.length} chars)`);
      // No keepalive: a field value can exceed its 64 KiB limit.
      void postJson(fetch, writeBackUrl('/field', { token, key, doc: currentDocument() }), {
        name,
        value,
      }).then(result => {
        if (result !== 'ok') showToast(WRITE_BACK_MESSAGES[result]);
      });
    });
  }

  // Block editing (opt-in, ?edit=1 / :MDView edit): clicking a block swaps it
  // for a field holding its source lines; a committed edit POSTs
  // {start, end, expected, text} to /edit, which rewrites those lines in the
  // source (standalone) or has Neovim edit its buffer (start mode). `expected`
  // makes a stale edit fail instead of overwriting newer text. Renders are held
  // back while an editor is open (see renderDocument) and flushed on close.
  let editEnabled = readEditState(token ?? '', key ?? '') ?? params.get('edit') === '1';
  // The newest text there is: the one held back behind an open editor, else the
  // one on screen. A re-render that is not caused by a push (a control update)
  // must start from this, or it would put the older text back.
  const currentText = (): string => gate.current(lastText);
  const toast = (message: string): void => showToast(message);
  const sendBlockEdit = (edit: BlockEdit): void => {
    clientLog(`edit: lines ${edit.start}-${edit.end} (${edit.text.length} chars)`);
    // `doc`: in "reuse" behavior the tab's key is a room, not the document on
    // screen; Neovim edits the buffer of the document the editor was opened on
    // (captured at open: a buffer switch while it was open must not retarget it).
    const { doc, ...payload } = edit;
    void postJson(fetch, writeBackUrl('/edit', { token, key, doc }), payload).then(result => {
      if (result !== 'ok') toast(WRITE_BACK_MESSAGES[result]);
    });
  };
  let blockEditor: BlockEditor | null = null;
  // Declared before the block editor, which asks about it as it is installed.
  let viewSwitch: ViewSwitch | null = null;
  // Keeps the newest scroll ping that arrived while an editor was open (see
  // onClose) and the window in which a scroll event is the echo of a ping.
  const scrollFollower = createScrollFollower({
    apply: ping => {
      if (container) applyScrollPing(container, ping);
    },
  });
  if (container) {
    container.classList.toggle('mdview-edit', editEnabled);
    blockEditor = installBlockEdit(container, {
      getText: () => lastText,
      getDocument: currentDocument,
      // The source view shows lines, not blocks: nothing to edit there.
      isEnabled: () => editEnabled && viewSwitch?.isSource() !== true,
      send: sendBlockEdit,
      notify: toast,
      onClose: () => {
        // A held-back render re-places the cursor marker and the selection itself.
        if (!gate.release() && container) {
          // Pings that arrived while the block was hidden could not place these.
          if (lastCursorLine >= 0) {
            updateCursorMarker(
              container,
              lastCursorLine,
              lastCursorCol >= 0 ? lastCursorCol : null,
              cursorMarkerMode,
            );
            updateCursorParagraph(container, lastCursorLine, cursorParagraphEnabled, lastText);
          }
          if (selectionEnabled && lastSelection) updateSelection(container, lastSelection);
        }
        // The scroll ping that was skipped (its block had no position) is
        // applied now, so the preview follows Neovim again.
        scrollFollower.catchUp();
      },
    });
  }

  if (container) {
    container.classList.toggle('mdview-click-cursor', clickCursorEnabled);
    installClickCursor(container, {
      // With block editing on, a click opens the block instead.
      isEnabled: () => clickCursorEnabled && (!editEnabled || viewSwitch?.isSource() === true),
      send: point => {
        holdScrollUntil = Date.now() + 800;
        lastCursorLine = point.line;
        lastCursorCol = point.col;
        updateCursorMarker(container, point.line, point.col, cursorMarkerMode);
        updateCursorParagraph(container, point.line, cursorParagraphEnabled, lastText);
        void postJson(
          fetch,
          writeBackUrl('/cursor', { token, key, doc: currentDocument() }),
          point,
        );
      },
    });
  }

  // "Rendered | Source" switch (Alt+Shift+S, :MDView source).
  viewSwitch = container
    ? installViewSwitch(container, {
        token,
        key,
        rerender: () => renderDocument(currentText()),
        blocked: () => (blockEditor?.isEditing() === true ? 'Close the block editor first' : null),
        notify: toast,
      })
    : null;

  // Link hover previews — the browser counterpart to markdown.nvim's
  // in-editor hover. Installed once rather than per render: the listeners are
  // delegated on `container`, which survives the content swap inside
  // renderDocument. Opt-out via ?hover=0.
  if (container && params.get('hover') !== '0') {
    installLinkHover(container, { key, token });
  }

  // In-page anchor links (a TOC's `[Setup](#setup)`) jump to their heading.
  // The rendered headings carry no ids, so the browser alone would not move.
  if (container) {
    const scroller = container;
    installAnchorJump(scroller, (el: HTMLElement) => scrollToBlock(scroller, el));
  }

  // Browser Back/Forward: Neovim announces the current document (\x04 ping) so
  // we can maintain history; on popstate we ask Neovim to reopen the target.
  // The reopen goes through /nav, so it needs the inbound poller (click_navigate,
  // on by default) to be running.
  installHistory({ navigateTo: (abs: string) => navigateTo(abs) });
  installBarSwitch(href => navigateTo(href));
  // Right-click on a buffer of a bar or a file of the dialog (render/barMenu).
  installBarMenu({
    send: href => {
      const copied = appState && copiedPath(href, appState);
      if (copied === null) navigateTo(href);
      else {
        navigator.clipboard.writeText(copied).then(
          () => showToast(`Copied: ${copied}`, document, 'ok'),
          () => showToast('The browser did not allow copying'),
        );
      }
    },
    // A change is in the file at once: nothing to save.
    without: isApp ? ['Save', 'Rename file…', 'Close saved'] : undefined,
  });

  // Click-to-reveal for private blocks (```private renders to [data-private],
  // blurred by default). Clicking one reveals/re-hides it; :MDViewReveal toggles
  // all at once (see applyControl).
  if (container) {
    container.addEventListener('click', ev => {
      const el = (ev.target as HTMLElement | null)?.closest?.(
        '[data-private]',
      ) as HTMLElement | null;
      if (el && container.contains(el)) el.toggleAttribute('data-revealed');
    });
  }

  // "Copy" button and right-click menu: rich or plain text (render/copyDoc.ts).
  if (container) {
    installCopyMenu(container, {
      notify: (message, ok) => showToast(message, document, ok ? 'ok' : 'error'),
      // "Open in a new Neovim buffer / tab" goes through /nav (render/newBuffer.ts).
      newBuffer:
        params.get('nav') === '1' && !isApp
          ? (lines, where) => navigateTo(newBufferHref(lines, currentDocument(), where))
          : undefined,
    });
  }

  // The controls around the document (?controls=1 from browser.controls; the
  // button and :MDView controls switch them live). Their code is fetched the
  // first time they are shown, and what came before is handed over then.
  let controlsOn = false;
  let frame: Frame | null = null;
  let frameLoading = false;
  const forFrame: Pick<ControlMessage, 'groups' | 'buffers'> = {};
  // The local app: what it last said, and its start page and dialog.
  let appState: AppState | null = null;
  const appView: Promise<AppView> | null =
    isApp && container
      ? import('./app').then(({ createApp }) => createApp(container, href => navigateTo(href)))
      : null;
  const withApp = (use: (view: AppView) => void): void => {
    appView?.then(use).catch(err => clientLog(`app failed: ${String(err)}`));
  };
  const atStart = (): boolean => appState?.start === true;
  const controlsButton =
    container && !isApp ? installControlsButton(() => askControls(true)) : null;
  const showControls = (on: boolean): void => {
    controlsOn = on;
    controlsButton?.setHidden(on);
    writeLiveParam(token, key, 'controls', on ? '1' : '0');
    if (!on) frame?.hide();
    else if (frame) frame.show();
    else if (container && !frameLoading) {
      frameLoading = true;
      import('./frame')
        .then(({ createFrame }) => {
          frame = createFrame({
            container,
            send: href => navigateTo(href),
            text: currentText,
            document: () => (isApp ? (currentDocument() ?? '') : shownPath(currentDocument(), key)),
            hide: isApp ? undefined : () => askControls(false),
            app: isApp ? { choose: what => withApp(view => view.choose(what)) } : undefined,
          });
          if (forFrame.groups !== undefined) frame.groups(forFrame.groups);
          if (forFrame.buffers !== undefined) frame.buffers(forFrame.buffers);
          if (controlsOn) frame.show();
          if (appState) frame.app(appState);
        })
        .catch(err => {
          clientLog(`controls failed: ${String(err)}`);
          showToast('The controls could not be loaded');
          showControls(false);
        })
        .finally(() => (frameLoading = false));
    }
  };
  // At once here, and told to Neovim, which keeps it and answers with the same.
  const askControls = (on: boolean): void => {
    showControls(on);
    navigateTo(setHref('browser.controls', on));
    if (!on) controlsButton?.focus();
  };

  // spotlight.nvim's highlights, mirrored from Neovim (see render/spotlightMirror.ts).
  // Holds the latest state the relay sent and repaints it after every render —
  // the render replaces the DOM the highlights were painted on.
  const spotlight = container ? createSpotlightMirror(container, { log: clientLog }) : null;

  // ```mermaid blocks as diagrams (see render/mermaid.ts). A diagram drawn after
  // the render pushes what is below it, so everything placed by position is
  // placed again.
  const mermaid = createMermaidView({
    log: clientLog,
    onDrawn: () => {
      if (!container || blockEditor?.isEditing() === true) return;
      notifyOverlayRender();
      if (lastCursorLine >= 0) {
        updateCursorMarker(
          container,
          lastCursorLine,
          lastCursorCol >= 0 ? lastCursorCol : null,
          cursorMarkerMode,
        );
        updateCursorParagraph(container, lastCursorLine, cursorParagraphEnabled, lastText);
      }
      if (selectionEnabled && lastSelection) updateSelection(container, lastSelection);
      spotlight?.reapply();
    },
  });
  window
    .matchMedia('(prefers-color-scheme: dark)')
    .addEventListener('change', () => mermaid.refreshTheme());
  void themed.then(() => mermaid.refreshTheme());

  // Opt-in reverse scroll (browser -> Neovim). While applying an incoming
  // nvim->browser scroll ping the scroll follower suppresses sends so the resulting
  // 'scroll' event doesn't bounce back to Neovim and create a feedback loop.
  if (container && params.get('rscroll') === '1') {
    // Visible hint that reverse scroll is on, so a viewer knows they may scroll
    // the preview themselves (otherwise it's an invisible capability).
    const badge = document.createElement('div');
    badge.className = 'mdview-rscroll-badge';
    badge.setAttribute('aria-hidden', 'true');
    badge.textContent = '⇅ scroll enabled';
    document.body.appendChild(badge);

    let lastSent = 0;
    container.addEventListener('scroll', () => {
      const now = Date.now();
      if (scrollFollower.suppressed()) return; // caused by an incoming ping
      if (now - lastSent < 120) return; // throttle
      lastSent = now;
      const max = container.scrollHeight - container.clientHeight;
      const ratio = max > 0 ? container.scrollTop / max : 0;
      try {
        void fetch(
          `/scrollback?token=${encodeURIComponent(token)}&key=${encodeURIComponent(key)}`,
          {
            method: 'POST',
            body: String(ratio),
            keepalive: true,
          },
        );
      } catch {
        /* reverse scroll is best-effort */
      }
    });
  }

  // Reassembles full text from the opt-in line-diff transport's envelopes. When
  // line_diff is off, no \x03 envelopes arrive and this stays unused.
  const doc = new DiffDoc();

  // Last rendered markdown, so a live control update (e.g. switching cursor mode
  // to/from "caret", which needs source-map spans) can re-render without waiting
  // for the next push from Neovim.
  let lastText = '';

  // Whether the previewed document is Markdown (WASM comrak+ammonia render)
  // or any other text file (syntax-highlighted read-only code view, only
  // ever reachable when the Lua side's any_file pushed one).
  // Decided per render from the document on screen (see shownPath), not from the
  // room's key: under browser.behavior = "reuse" the key stays the first document.
  let renderedAsMarkdown: boolean | null = null;
  let renderedPath: string | null = null;

  // Render the current document into the preview container: through the WASM
  // module for Markdown (output already sanitized inside WASM — safe to
  // assign to innerHTML), or as a single highlighted code block for anything
  // else (built via DOM APIs, not innerHTML — see render/plainText.ts).
  const renderNow = (text: string): void => {
    if (!container) return;
    if (atStart()) {
      // Shown when the start page goes.
      lastText = text;
      return;
    }
    const docPath = shownPath(currentDocument(), key);
    const docIsMarkdown = isMarkdownPath(docPath);
    // The marker of a picture comes before the ping that names it: keep the
    // document on screen until then instead of showing the marker.
    if (imageVersion(text) !== null && !isImagePath(docPath)) {
      lastText = text;
      return;
    }
    try {
      renderedAsMarkdown = docIsMarkdown;
      renderedPath = docPath;
      viewSwitch?.setAvailable(docIsMarkdown);
      if (isImagePath(docPath)) {
        lastText = text;
        if (renderImageView(container, text, docPath, key, token)) {
          applyImages(container, imageMode, lightbox);
        }
      } else if (docIsMarkdown && viewSwitch?.isSource()) {
        const ranges = private_line_ranges(text);
        lastText = text;
        renderSource(container, text, ranges);
      } else if (docIsMarkdown) {
        // Rendered first: if the renderer throws, the DOM is untouched and
        // `lastText` still names the text that DOM was rendered from.
        const html = render_markdown(text, wantSourceMap);
        lastText = text;
        container.innerHTML = html;
        // Make external links open in a new tab so a click doesn't navigate
        // the preview away (default; see browser.external_links).
        markExternalLinks(container, externalLinkMode);
        // Relative image targets need the /asset route to actually load —
        // see render/localImages.ts.
        resolveLocalImages(container, key, token, docPath);
        applyImages(container, imageMode, lightbox);
        mermaid.allowLoading(imageMode === 'inline');
        mermaid.apply(container);
        // innerHTML above also wiped any blank-line spacers — reinsert them.
        applyBlankLineSpacing(container, blankLinesEnabled);
        // comrak emits task-list checkboxes disabled; re-enable them each
        // render so they stay clickable (the delegated change handler is
        // installed once). Skipped when sync is off (?sync=0) — then they
        // stay read-only.
        if (taskSyncEnabled) enableTaskCheckboxes(container);
      } else {
        lastText = text;
        renderPlainText(container, text, docPath);
      }
      // Highlight fenced/plain code after the DOM is in place. Fire and
      // forget (the highlighter is async for Shiki) — it only adds/replaces
      // markup on the trusted, already-rendered DOM and never throws.
      void highlight(highlighter, container).then(() => spotlight?.reapply());
      // The spotlights go on right away too, so a re-render does not flash
      // them off until the highlighter has finished; the repaint above is for
      // the code blocks it rebuilds, which takes the painted ranges with it.
      spotlight?.reapply();
      // Overlays derive from the document (headings, positions): let them
      // refresh against the new content, before anything is measured.
      notifyOverlayRender();
      frame?.rendered();
      // The render above wiped the cursor marker element; re-place it. For a
      // plain-text document there's no data-sourcepos, so this is a no-op
      // (see cursorMarker.ts's pickScrollTarget fallback).
      if (lastCursorLine >= 0) {
        updateCursorMarker(
          container,
          lastCursorLine,
          lastCursorCol >= 0 ? lastCursorCol : null,
          cursorMarkerMode,
        );
        updateCursorParagraph(container, lastCursorLine, cursorParagraphEnabled, lastText);
      }
      // Same for the visual-selection mirror: the render wiped its layer, and
      // the selection it draws is still the current one.
      if (selectionEnabled && lastSelection) updateSelection(container, lastSelection);
      // A picture that is gone or blurred now must not stay up in the lightbox.
      lightbox.sync(container);
      if (firstRender) {
        firstRender = false;
        clientLog(`first render ok (${text.length} bytes)`);
      }
    } catch (err) {
      console.error('[mdview] render failed', err);
      clientLog(`render failed: ${String(err)}`);
    }
  };

  // An open block editor sits in the DOM a render would replace: the gate holds
  // the text back and renders it when the editor closes. `lastText` stays the
  // text the DOM was rendered from, which is what an edit's `expected` is cut from.
  const gate = createRenderGate({
    isHeld: () => blockEditor?.isEditing() === true,
    render: renderNow,
  });
  const renderDocument = (text: string): void => {
    if (container) gate.push(text);
  };

  // Apply a fence-highlight payload from Neovim, then repaint the code blocks.
  // Only ever sent while browser.highlighter = "nvim"; under any other
  // highlighter the Lua side never collects it, so this stays unused. A
  // malformed payload clears the spans, which drops every block back to
  // highlight.js rather than leaving stale colors.
  const applySpans = (json: string): void => {
    if (!container) return;
    void (async () => {
      try {
        const { setSpans } = await import('./highlight/nvim');
        let parsed: unknown = null;
        try {
          parsed = JSON.parse(json);
        } catch {
          parsed = null;
        }
        setSpans(parsed);
        await highlight(highlighter, container);
        // The repaint of the code blocks rebuilt their text nodes.
        spotlight?.reapply();
      } catch (err) {
        console.error('[mdview] fence spans failed', err);
      }
    })();
  };

  const applyApp = (state: AppState): void => {
    if (!isApp || !container) return;
    const was = atStart();
    if (state.start && !was) {
      blockEditor?.cancel();
      lightbox.close();
      lastText = '';
      forgetDocument();
    }
    appState = state;
    document.body.classList.toggle('mdview-at-start', state.start);
    if (state.start) {
      withApp(view => {
        if (appState?.start) view.start(appState);
      });
      if (!was) container.scrollTop = 0;
    } else if (was) renderDocument(currentText());
    const name = splitPath(currentDocument() ?? '').name;
    document.title = name ? `${name} · mdview` : 'mdview';
    frame?.rendered();
    frame?.app(state);
  };

  // Apply a live control update (:MDViewCursor / :MDViewZoom). Best-effort: a
  // malformed payload is ignored rather than breaking the preview.
  const applyControl = (json: string): void => {
    const msg = parseControl(json);
    if (!msg) return;
    // Overlay toggles: a single {name, on} or a batch {name: bool, …}.
    if (msg.overlay) setOverlay(msg.overlay.name, msg.overlay.on);
    if (msg.overlays) setOverlays(msg.overlays);
    // Overlay-addressed payload: {overlayData: {name, data}}.
    if (msg.overlayData) dispatchOverlayControl(msg.overlayData.name, msg.overlayData.data);
    if (msg.reveal !== undefined && container) {
      // Reveal/hide all private blocks at once (:MDViewReveal).
      container.classList.toggle('mdview-reveal-all', msg.reveal);
      // A private picture must not stay up in the lightbox once hidden again.
      lightbox.sync(container);
    }
    if (msg.cursorBlink !== undefined) {
      // Applied before the mode below, so a message carrying both places the
      // marker once, already with the new blink.
      setCursorBlink(parseCursorBlink(msg.cursorBlink));
      if (msg.cursor === undefined && container && blockEditor?.isEditing() !== true) {
        updateCursorMarker(
          container,
          lastCursorLine,
          lastCursorCol >= 0 ? lastCursorCol : null,
          cursorMarkerMode,
        );
      }
    }
    if (msg.cursor !== undefined) {
      const mode = parseCursorMarkerMode(msg.cursor);
      cursorMarkerMode = mode;
      const needSourceMap = needsSourceMap();
      if (needSourceMap !== wantSourceMap) {
        // Toggling caret changes whether the renderer must emit source-position
        // spans, so re-render the current document with the new setting.
        wantSourceMap = needSourceMap;
        if (container) renderDocument(currentText());
      } else if (container && blockEditor?.isEditing() !== true) {
        // (With an editor open the block is hidden: onClose places it.)
        updateCursorMarker(
          container,
          lastCursorLine,
          lastCursorCol >= 0 ? lastCursorCol : null,
          cursorMarkerMode,
        );
      }
    }
    if (msg.cursorParagraph !== undefined && container) {
      // `:MDView paragraph` switching the block highlight on/off. Sent with the
      // current color of the highlight group, so a changed color comes along.
      cursorParagraphEnabled = msg.cursorParagraph;
      if (msg.hasCursorParagraphBg) {
        applyParagraphColor(container, parseParagraphColor(msg.cursorParagraphBg));
      }
      // (With an editor open the block is hidden: onClose places it.)
      if (blockEditor?.isEditing() !== true) {
        updateCursorParagraph(container, lastCursorLine, cursorParagraphEnabled, lastText);
      }
    }
    if (msg.zoom !== undefined) {
      applyZoom(msg.zoom);
    }
    if (msg.hasDisplayLang) {
      // The preview shows a translation (browser.display_lang): say so, and
      // whether it is still running. `false` removes the badge.
      applyLangStatus(document, parseLangStatus(msg.displayLang));
    }
    if (msg.sourceView !== undefined) {
      // `:MDView source`: "toggle" lets the tab decide, its button may have moved.
      if (msg.sourceView === 'toggle') viewSwitch?.toggle();
      else viewSwitch?.set(msg.sourceView);
    }
    if (msg.images !== undefined && container) {
      imageMode = parseImageMode(msg.images);
      writeImageMode(token ?? '', key ?? '', imageMode);
      mermaid.allowLoading(imageMode === 'inline');
      // The source view and plain text files have no images to change.
      if (
        isImagePath(renderedPath ?? '') ||
        (viewSwitch?.isSource() !== true && renderedAsMarkdown)
      ) {
        applyImages(container, imageMode, lightbox);
      }
    }
    if (msg.blankLines !== undefined && container) {
      blankLinesEnabled = msg.blankLines;
      // Blocks are already in the DOM — just add/remove spacers, no re-render.
      // The source view has every blank line already.
      if (viewSwitch?.isSource() !== true) applyBlankLineSpacing(container, blankLinesEnabled);
    }
    if (msg.notice !== undefined) {
      // A short message from Neovim for the person at the preview, e.g. that a
      // block edit was not applied. Shown as text, never as markup.
      const action = msg.noticeAction;
      showToast(
        msg.notice,
        document,
        msg.noticeKind,
        action && { label: action.label, onClick: () => navigateTo(TAB_ACT_NORMAL_HREF) },
      );
      noteInDialog(msg.notice);
    }
    if (msg.editBlocks !== undefined && container) {
      // `:MDView edit` switching block editing on/off for this session. Off
      // closes an open editor without sending its content.
      editEnabled = msg.editBlocks;
      writeEditState(token ?? '', key ?? '', editEnabled);
      container.classList.toggle('mdview-edit', editEnabled);
      if (!editEnabled) blockEditor?.cancel();
      blockEditor?.sync();
    }
    if (msg.tabs !== undefined) {
      // The bar of Neovim tabs (:MDView tabbar). A click asks Neovim to switch;
      // the bar moves only when Neovim reports the new list.
      applyTabs(msg.tabs, id => navigateTo(tabHref(id)));
    }
    if (msg.buffers !== undefined) applyBuffers(msg.buffers, href => navigateTo(href));
    // Neovim sends `caseDir` with the lists: the case icon of the group bar.
    if (msg.groups !== undefined) {
      applyGroups(msg.groups, href => navigateTo(href), document, msg.caseDir ?? false);
      controlsButton?.place();
      if (isApp) {
        document.getElementById('mdview-groupbar')?.setAttribute('aria-label', 'Open files');
      }
      forFrame.groups = msg.groups;
      frame?.groups(msg.groups);
    }
    if (msg.buffers !== undefined) {
      forFrame.buffers = msg.buffers;
      frame?.buffers(msg.buffers);
    }
    if (msg.app) applyApp(msg.app);
    const folder = msg.browse;
    if (folder) withApp(view => view.browse(folder));
    if (msg.settings) frame?.settings(msg.settings);
    if (msg.controls !== undefined && msg.controls !== controlsOn) showControls(msg.controls);
    // The answer to "Open…" of those bars: a pick asks Neovim to open the file.
    if (msg.files !== undefined) showFiles(msg.files, href => navigateTo(href));
    if (msg.openFiles !== undefined) updateOpenFiles(msg.openFiles);
    if (msg.filePlaces !== undefined) updatePlaces(msg.filePlaces);
    if (msg.clickCursor !== undefined && container) {
      clickCursorEnabled = msg.clickCursor;
      container.classList.toggle('mdview-click-cursor', clickCursorEnabled);
      if (needsSourceMap() !== wantSourceMap) {
        wantSourceMap = needsSourceMap();
        renderDocument(currentText());
      }
    }
    // What a tab knew only from its URL. Kept for a reload, whose URL is still the old one.
    const keep = (name: LiveParam, value: string): void => writeLiveParam(token, key, name, value);
    if (msg.theme !== undefined) {
      keep('theme', msg.theme);
      void applyTheme(msg.theme).then(() => {
        mermaid.refreshTheme();
        // Shiki writes its colors into the code blocks.
        if (highlighter === 'shiki') renderDocument(currentText());
      });
    }
    let stale = false;
    if (msg.highlighter !== undefined) {
      highlighter = parseHighlighter(msg.highlighter);
      keep('hl', highlighter);
      stale = true;
    }
    if (msg.externalLinks !== undefined) {
      externalLinkMode = parseExternalLinkMode(msg.externalLinks);
      keep('extlinks', externalLinkMode);
      stale = true;
    }
    if (msg.linkClick !== undefined) {
      linkClick = parseLinkClick(msg.linkClick);
      keep('linkclick', linkClick);
    }
    if (msg.syncCheckboxes !== undefined) {
      taskSyncEnabled = msg.syncCheckboxes;
      keep('sync', taskSyncEnabled ? '1' : '0');
      stale = true;
    }
    if (msg.syncFields !== undefined) {
      fieldSyncEnabled = msg.syncFields;
      keep('fields', fieldSyncEnabled ? '1' : '0');
    }
    if (stale) renderDocument(currentText());
    if (msg.selectionSync !== undefined && container) {
      // `:MDView selection` switching the mirror on/off for this session. The
      // mirror places its rectangles from the renderer's inline source-position
      // spans, so enabling it re-renders once to get them -- deliberately here,
      // at the toggle, rather than in the middle of the first thing being
      // pointed at.
      selectionEnabled = msg.selectionSync;
      if (!selectionEnabled) {
        lastSelection = null;
        updateSelection(container, null);
      }
      const needSourceMap = needsSourceMap();
      if (needSourceMap !== wantSourceMap) {
        wantSourceMap = needSourceMap;
        renderDocument(currentText());
      }
    }
    if (msg.hasSelection && container) {
      // `false` (Neovim left visual mode, or :MDView selection off) parses to
      // null, which clears the highlight.
      lastSelection = parseSelection(msg.selection);
      if (!lastSelection) {
        updateSelection(container, null);
      } else if (!wantSourceMap) {
        // The mirror places its rectangles from the inline source-position
        // spans, so a tab opened with ?sel=0 has to re-render once to get
        // them — but only now that there is actually something to draw.
        selectionEnabled = true;
        wantSourceMap = true;
        renderDocument(currentText());
      } else {
        selectionEnabled = true;
        if (blockEditor?.isEditing() !== true) updateSelection(container, lastSelection);
      }
    }
  };

  const showSessionNote = (text: string): void => {
    if (!container) return;
    const note = document.createElement('p');
    note.className = 'mdview-session-note';
    note.setAttribute('role', 'status');
    note.textContent = text;
    container.replaceChildren(note);
  };

  // The bar of Neovim tabs: the relay keeps no controls for a tab that was not
  // connected yet, so a (re)loaded tab asks Neovim for the list once its
  // socket is up and listening. The answer comes through /nav, which needs
  // click-to-navigate.
  const askForTabs = params.get('tabbar') === '1' && params.get('nav') === '1';

  transport.onMessage((rawMessage: string) => {
    if (rawMessage.startsWith(CLOSE_MESSAGE_PREFIX)) {
      // Session stopped — close this tab. window.close() only works for
      // script-opened windows in some browsers; if it's blocked, show a note
      // so the tab isn't left silently stale.
      frame?.ended();
      const stopped = (): void => {
        showSessionNote('mdview session stopped — you can close this tab.');
      };
      if (isApp) {
        void transport.close();
        window.close();
        appState = null;
        showSessionNote('mdview has stopped. Start it again to go on.');
        return;
      }
      // A tab of its own for one linked document is not taken over.
      if (params.get('reuse') === '0' || /^tab\d*:/.test(key)) {
        clientLog('close signal received; closing tab');
        window.close();
        stopped();
        return;
      }
      // The tab stays for the next :MDView start (browser.reuse_orphan_tab).
      clientLog('close signal received; waiting for the next session');
      void transport.close();
      showSessionNote('Waiting for mdview… (:MDView start takes this tab over)');
      waitForSession({
        host: location.host,
        token,
        onUrl: query => location.replace(`${location.pathname}${query}`),
        onGiveUp: stopped,
      });
      return;
    }

    if (rawMessage.startsWith(DOC_MESSAGE_PREFIX)) {
      const announced = rawMessage.slice(DOC_MESSAGE_PREFIX.length);
      // The relay replays the latest ping when the socket reconnects: for the
      // document that is already shown nothing changed, and the mirrored
      // selection must stay.
      const changed = onDocChange(announced);
      if (changed) frame?.rendered();
      // The content of a buffer switch came before this ping, so it was rendered
      // as the previous document: do it again when the kind of document differs.
      if (container && needsRerenderAfterDocChange(renderedAsMarkdown, renderedPath, announced)) {
        renderDocument(currentText());
      }
      // A selection addresses lines of the document it was made in; carrying
      // it into the next one would highlight unrelated text.
      if (changed) {
        lightbox.close();
        // Images of the new document may have been asked for before the relay
        // knew its folder: render once more so they load.
        if (container?.querySelector('.mdview-img-error')) renderDocument(currentText());
        lastSelection = null;
        if (container) updateSelection(container, null);
      }
      return;
    }

    if (rawMessage.startsWith(CONTROL_MESSAGE_PREFIX)) {
      applyControl(rawMessage.slice(CONTROL_MESSAGE_PREFIX.length));
      return;
    }

    if (rawMessage.startsWith(SPANS_MESSAGE_PREFIX)) {
      // The buffer's own fence highlighting (browser.highlighter = "nvim").
      // Arrives on its own channel, after the content it describes, so the
      // document is already rendered and only needs repainting.
      applySpans(rawMessage.slice(SPANS_MESSAGE_PREFIX.length));
      return;
    }

    if (rawMessage.startsWith(KEYS_MESSAGE_PREFIX)) {
      // The keys pressed in Neovim, for the keycast overlay (a no-op while it is off).
      const text = parseKeycast(rawMessage.slice(KEYS_MESSAGE_PREFIX.length));
      if (text !== null) dispatchOverlayControl('keycast', text);
      return;
    }

    if (rawMessage.startsWith(SPOTLIGHT_MESSAGE_PREFIX)) {
      // Neovim's spotlights (and their colors): store and paint them. Arrives
      // on its own channel, also right after connecting, before or after the
      // first render — reapply() after each render covers the other order.
      spotlight?.update(rawMessage.slice(SPOTLIGHT_MESSAGE_PREFIX.length));
      return;
    }

    if (!container) return;

    if (rawMessage.startsWith(SCROLL_MESSAGE_PREFIX)) {
      // The block being edited is display:none, so it has no position to scroll
      // to or to put the cursor bar on: the ping still updates the remembered
      // cursor line, the placement happens again after the editor closed.
      const editing = blockEditor?.isEditing() === true;
      // The scrollTop it sets fires a 'scroll' event; the follower suppresses
      // reverse-scroll sends briefly so it doesn't echo back to Neovim.
      if (Date.now() >= holdScrollUntil) scrollFollower.receive(rawMessage, editing);
      // The same ping carries the cursor line (and column) — update the marker.
      const cursor = parseCursorFields(rawMessage.slice(SCROLL_MESSAGE_PREFIX.length));
      if (cursor) {
        lastCursorLine = cursor.line;
        lastCursorCol = cursor.col;
        // Before the marker: an overlay may resize the block it measures.
        notifyOverlayCursor(cursor.line, lastCursorCol >= 0 ? lastCursorCol : 0);
        if (!editing) {
          updateCursorMarker(
            container,
            cursor.line,
            lastCursorCol >= 0 ? lastCursorCol : null,
            cursorMarkerMode,
          );
          updateCursorParagraph(container, cursor.line, cursorParagraphEnabled, lastText);
        }
      }
      return;
    }

    // Opt-in line-diff transport: \x03-prefixed full/diff envelopes. DiffDoc
    // reassembles the current text; a desynced diff returns null and is skipped
    // (the next full snapshot resyncs), so we only re-render on real changes.
    if (isEnvelope(rawMessage)) {
      const text = doc.apply(rawMessage);
      if (text !== null) renderDocument(text);
      return;
    }

    // Default transport: the message IS the full document.
    renderDocument(rawMessage);
  });
  if (askForTabs) navigateTo(TAB_REFRESH_HREF);
  if (params.get('controls') === '1') showControls(true);
  if (isApp) {
    const from = params.get('from');
    const link = params.get('link');
    if (from !== null || link !== null) {
      // Followed once: a reload stays where the tab is by then.
      const url = new URL(location.href);
      url.searchParams.delete('from');
      url.searchParams.delete('link');
      history.replaceState(history.state, '', url);
    }
    navigateTo(helloHref(from, link));
  }
}

boot().catch(err => console.error('[mdview] boot failed:', err));
