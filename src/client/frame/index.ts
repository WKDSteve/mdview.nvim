// src/client/frame/index.ts
//
// The controls around the document (browser.controls, :MDView controls, "Show
// all controls"): a head, a rail with side panels, a bar over the document, the
// outline, a status bar, the options and the palette. Loaded when they are
// first shown; the plain preview never fetches any of it.
//
// The document stays where it is: #mdview-root remains a child of <body> and
// the scroll viewport, and so do the bars of Neovim's tabs and buffers. The
// frame puts its parts next to them and lays <body> out as a grid (frame.css).
//
// What a setting is and does comes from Neovim (render/settings). Without an
// answer the frame says so and offers what the page can do alone.

import './frame.css';
import { headings, scrollToBlock, type HeadingInfo } from '../render/docModel';
import {
  SETTINGS_LIST_HREF,
  setHref,
  type Setting,
  type Settings,
  type SettingValue,
} from '../render/settings';
import {
  bufferHref,
  FILES_HREF,
  groupHref,
  type BufEntry,
  type GroupEntry,
} from '../render/tabBar';
import {
  closeFolderHref,
  joinPath,
  openPathHref,
  splitPath,
  type AppState,
} from '../render/appState';
import { match } from '../render/filePicker';
import { PANELS, readArrangement, writeArrangement, type PanelId } from './arrangement';
import { neovimCommands, type Command } from './commands';
import { actionRow, settingRow, valueText, type Row } from './controls';
import { button, el, refill } from './dom';
import { factsOf, shortPath } from './facts';
import { createOptions } from './options';
import { createPalette } from './palette';

export interface FrameDeps {
  container: HTMLElement;
  /** POST a request to Neovim. */
  send: (href: string) => void;
  /** The source of the document on screen. */
  text: () => string;
  document: () => string;
  /** Back to the plain preview; the local app has none. */
  hide?: () => void;
  /** The local app: no Neovim behind the page. */
  app?: { choose: (what: 'file' | 'folder') => void };
}

export interface Frame {
  show(): void;
  hide(): void;
  settings(settings: Settings): void;
  groups(groups: GroupEntry[] | false): void;
  buffers(buffers: BufEntry[] | false): void;
  /** The local app: its open folders. */
  app(state: AppState): void;
  /** The document was rendered again, or is another one. */
  rendered(): void;
  /** The session ended: nobody answers any more. */
  ended(): void;
}

/** How long Neovim may take to answer before the frame says that it does not. */
export const ANSWER_MS = 4000;
/** Below these widths the panels lie over the document and start closed (as in frame.css). */
const MEDIUM = '(max-width: 70rem)';
const NARROW = '(max-width: 48rem)';

const PANEL: Record<PanelId, { label: string; groups: string[] }> = {
  files: { label: 'Files', groups: ['files'] },
  view: { label: 'View', groups: ['appearance', 'reading'] },
  write: { label: 'Write', groups: ['writing'] },
  present: { label: 'Present', groups: ['presenting'] },
  language: { label: 'Language', groups: ['language'] },
  session: { label: 'Session', groups: ['session'] },
};
/** In the options only: seldom changed, or the frame has a control of its own. */
const NOT_IN_PANEL = new Set([
  'browser.highlighter',
  'browser.external_links',
  'browser.link_click',
  'browser.write_back_save_debounce_ms',
  'browser.buffer_colors',
  'browser.behavior',
  'browser.auto_reload',
  'browser.cursor_blink',
  'browser.overlays.toc',
  'browser.controls',
  'scroll_sync_mode',
  'scroll_sync_top_offset',
]);

/** The panels that hold something without Neovim. */
const APP_PANELS: readonly PanelId[] = ['files', 'view', 'write', 'session'];
/** From this many files on a list has a search. */
const SEARCH_FROM = 12;
/** At most this many files of a folder are listed; the search narrows the rest. */
const MAX_LISTED = 300;

type Answer = 'asking' | 'yes' | 'no' | 'ended';
const ANSWER_TEXT: Record<Answer, string> = {
  asking: 'Asking Neovim…',
  yes: 'Neovim connected',
  no: 'Neovim does not answer',
  ended: 'The session has ended',
};
const APP_ANSWER_TEXT: Record<Answer, string> = {
  asking: 'Asking mdview…',
  yes: 'mdview is running',
  no: 'mdview does not answer',
  ended: 'mdview has stopped',
};

export function createFrame(deps: FrameDeps): Frame {
  const { container } = deps;
  const panels = deps.app ? APP_PANELS : PANELS;
  const answerText = deps.app ? APP_ANSWER_TEXT : ANSWER_TEXT;
  const arrangement = readArrangement();
  if (!panels.includes(arrangement.panel)) arrangement.panel = 'view';
  let shown = false;
  let known: Settings | null = null;
  let answer: Answer = 'asking';
  let waiting: ReturnType<typeof setTimeout> | undefined;
  let groups: GroupEntry[] = [];
  let buffers: BufEntry[] = [];
  let app: AppState | null = null;
  let fileQuery = '';
  let sideOpen = false;
  let outlineOpen = false;

  const medium = window.matchMedia(MEDIUM);
  const narrow = window.matchMedia(NARROW);

  const find = (id: string): Setting | undefined => known?.items.find(item => item.id === id);
  const send = (href: string): void => {
    deps.send(href);
    if (answer === 'ended') return;
    clearTimeout(waiting);
    waiting = setTimeout(() => {
      answer = 'no';
      // A switch that was moved goes back to what Neovim last said.
      refresh();
    }, ANSWER_MS);
  };
  const set = (id: string, value: SettingValue): void => send(setHref(id, value));

  const options = createOptions(send);
  const palette = createPalette(() => [
    ...pageCommands(),
    ...(known ? neovimCommands(known, send) : []),
  ]);

  // ---- the parts ------------------------------------------------------------

  const head = el('header', { id: 'mdview-frame-head' });
  const rail = el('nav', { id: 'mdf-rail', 'aria-label': 'Panels' });
  const side = el('section', { id: 'mdf-side' });
  const bar = el('div', { id: 'mdf-docbar', role: 'region', 'aria-label': 'This document' });
  const outline = el('aside', { id: 'mdf-outline', 'aria-label': 'On this page' });
  const status = el('footer', { id: 'mdf-status' });

  const keep = (): void => writeArrangement(arrangement);
  const showSide = (open: boolean, panel: PanelId = arrangement.panel): void => {
    sideOpen = open;
    arrangement.panel = panel;
    if (!narrow.matches) arrangement.side = open;
    else if (open && outlineOpen) outlineOpen = false;
    keep();
    drawRail();
    drawSide();
    drawBar();
    outline.hidden = !outlineOpen;
  };
  const showOutline = (open: boolean): void => {
    const focused = outline.contains(document.activeElement);
    outlineOpen = open;
    if (!medium.matches) arrangement.outline = open;
    else if (open && narrow.matches && sideOpen) showSide(false);
    keep();
    drawOutline();
    drawBar();
    if (focused && !open) bar.querySelector<HTMLElement>('[data-outline]')?.focus();
  };
  const showWide = (wide: boolean): void => {
    arrangement.wide = wide;
    keep();
    document.body.classList.toggle('mdview-wide', wide);
    wideSwitch.checked = wide;
  };

  // A setting of this browser, not of Neovim: a screen is wide, an editor is not.
  const wideSwitch = el('input', {
    type: 'checkbox',
    role: 'switch',
    class: 'mdf-switch',
    id: 'mdf-wide',
  });
  wideSwitch.addEventListener('change', () => showWide(wideSwitch.checked));
  const wideRow = el(
    'div',
    { class: 'mdf-row' },
    el(
      'span',
      { class: 'mdf-row-text' },
      el('label', { for: 'mdf-wide' }, 'Use the full width'),
      el('small', {}, 'In this browser'),
    ),
    wideSwitch,
  );

  const openFile = (): void => (deps.app ? deps.app.choose('file') : send(FILES_HREF));

  function pageCommands(): Command[] {
    const open = (panel: PanelId) => () => showSide(true, panel);
    return [
      { label: 'Open a file', run: openFile },
      ...(deps.app ? [{ label: 'Open a folder', run: () => deps.app?.choose('folder') }] : []),
      { label: 'Open the options', run: () => options.toggle() },
      ...(deps.hide
        ? [{ label: 'Hide all controls', command: 'controls off', run: deps.hide }]
        : []),
      ...panels.map(id => ({ label: `Side bar: ${PANEL[id].label}`, run: open(id) })),
      {
        label: 'Outline of this page',
        state: outlineOpen ? 'on' : 'off',
        run: () => showOutline(!outlineOpen),
      },
      {
        label: 'Use the full width',
        state: arrangement.wide ? 'on' : 'off',
        run: () => showWide(!arrangement.wide),
      },
    ];
  }

  function drawHead(): void {
    const { folder, name } = shortPath(deps.document());
    const search = button({
      icon: 'find',
      text: 'Commands and options',
      title: 'Commands and options (Ctrl+K)',
      class: 'mdf-find',
      onClick: palette.open,
    });
    search.append(el('kbd', { 'aria-hidden': 'true' }, 'Ctrl K'));
    refill(head, [
      el('span', { class: 'mdf-brand' }, el('i', { 'aria-hidden': 'true' }, 'M↓'), 'mdview'),
      el(
        'div',
        { class: 'mdf-path' },
        folder && el('span', {}, `${folder} / `),
        el('b', {}, name || 'Start'),
      ),
      search,
      button({
        icon: 'options',
        name: 'Options',
        class: 'mdf-icon-button',
        onClick: () => options.toggle(),
      }),
      deps.hide &&
        button({
          icon: 'plain',
          name: 'Hide all controls',
          class: 'mdf-icon-button',
          onClick: deps.hide,
        }),
    ]);
  }

  function drawRail(): void {
    rail.classList.toggle('mdf-rail-icons', arrangement.icons);
    refill(rail, [
      ...panels.map(id =>
        button({
          icon: id,
          text: PANEL[id].label,
          title: PANEL[id].label,
          class: 'mdf-rail-button',
          pressed: sideOpen && arrangement.panel === id,
          onClick: () => showSide(!(sideOpen && arrangement.panel === id), id),
        }),
      ),
      el('span', { class: 'mdf-gap' }),
      button({
        icon: 'options',
        text: 'Options',
        title: 'Options',
        class: 'mdf-rail-button',
        onClick: () => options.toggle(),
      }),
      button({
        icon: 'side',
        text: arrangement.icons ? 'Show names' : 'Icons only',
        title: arrangement.icons ? 'Show names' : 'Icons only',
        class: 'mdf-rail-button mdf-rail-fold',
        onClick: () => {
          arrangement.icons = !arrangement.icons;
          keep();
          drawRail();
        },
      }),
    ]);
  }

  /** What is said instead of switches while Neovim has not answered. */
  function silence(): HTMLElement[] {
    if (answer === 'yes' || (known && answer === 'asking')) return [];
    const note = el('p', { class: 'mdf-note', role: 'status' }, `${answerText[answer]}.`);
    if (answer !== 'no') return [note];
    if (deps.app) {
      note.append(' Start it again to go on.');
      return [note, button({ text: 'Ask again', onClick: ask })];
    }
    note.append(
      ' The switches need a way back to it: ',
      el('code', {}, 'experimental.click_navigate'),
      ' in setup() is one, and it is on unless your config turns it off.',
    );
    return [note, button({ text: 'Ask again', onClick: ask })];
  }

  let rows: Row[] = [];
  let sideKey = '';
  function drawSide(): void {
    side.hidden = !sideOpen;
    if (!sideOpen) return;
    const id = arrangement.panel;
    const { label, groups: wanted } = PANEL[id];
    const items = (known?.items ?? []).filter(
      item => wanted.includes(item.group) && !item.later && !NOT_IN_PANEL.has(item.id),
    );
    const files = id === 'files' ? [groups, buffers, app?.folders] : [];
    const key = JSON.stringify([id, answer, items.map(item => item.id), files, deps.document()]);
    if (key === sideKey) {
      for (const row of rows) {
        const item = find(row.id);
        if (item) row.update(item);
      }
      return;
    }
    sideKey = key;
    rows = items.map(item => settingRow(item, 'mdf-s', send));
    const actions = (known?.actions ?? []).filter(
      action => wanted.includes(action.group) && action.id !== 'source',
    );
    side.setAttribute('aria-label', label);
    refill(side, [
      el(
        'div',
        { class: 'mdf-panel-head' },
        el('h2', {}, label),
        button({
          icon: 'close',
          name: 'Close the side bar',
          class: 'mdf-icon-button',
          onClick: () => {
            showSide(false);
            rail.querySelectorAll('button')[panels.indexOf(id)]?.focus();
          },
        }),
      ),
      ...silence(),
      ...(id === 'files' ? filesPart() : []),
      ...rows.map(row => row.root),
      id === 'view' && wideRow,
      actions.length > 0 &&
        el('div', { class: 'mdf-actions' }, ...actions.map(action => actionRow(action, send))),
      button({
        text: 'More options',
        class: 'mdf-link',
        onClick: () => options.toggle(wanted[0]),
      }),
    ]);
  }

  function filesPart(): HTMLElement[] {
    const entry = (buf: BufEntry, href: string, current: boolean): HTMLElement => {
      const node = button({
        icon: 'document',
        text: buf.name,
        title: buf.modified ? `${buf.name} (unsaved changes)` : buf.name,
        class: 'mdf-file',
        onClick: () => !current && send(href),
      });
      if (current) node.setAttribute('aria-current', 'true');
      if (buf.modified) node.append(el('em', {}, 'unsaved'));
      return el('li', {}, node);
    };
    const lists = groups.length
      ? groups.map(group => ({
          label: groups.length > 1 ? `Tab ${group.nr}` : 'Open files',
          items: group.buffers.map(b =>
            entry(b, groupHref(group.id, b.id), group.current && b.current),
          ),
        }))
      : [{ label: 'Open files', items: buffers.map(b => entry(b, bufferHref(b.id), b.current)) }];
    return [
      el(
        'div',
        { class: 'mdf-actions' },
        button({ icon: 'document', text: 'Open a file', onClick: openFile }),
        deps.app &&
          button({
            icon: 'files',
            text: 'Open a folder',
            onClick: () => deps.app?.choose('folder'),
          }),
      ),
      ...lists
        .filter(list => list.items.length > 0)
        .flatMap(list => [el('h3', {}, list.label), el('ul', {}, ...list.items)]),
      ...(app && app.folders.length > 0 ? foldersPart(app) : []),
    ];
  }

  /** The files of the folders opened in the local app. */
  function foldersPart(state: AppState): HTMLElement[] {
    const shownPath = state.docs.find(doc =>
      groups.some(g => g.buffers.some(b => b.current && b.id === doc.id)),
    )?.path;
    const lists = state.folders.map(folder => ({ folder, list: el('ul') }));
    const note = el('p', { class: 'mdf-empty', role: 'status' });
    const fill = (): void => {
      let found = 0;
      let cut = false;
      for (const { folder, list } of lists) {
        const hits = match(folder.files, fileQuery);
        found += hits.length;
        cut ||= hits.length > MAX_LISTED || folder.truncated;
        list.replaceChildren(
          ...hits.slice(0, MAX_LISTED).map(file => {
            const path = joinPath(folder.path, file);
            const node = button({
              icon: 'document',
              text: file,
              title: path,
              class: 'mdf-file',
              onClick: () => send(openPathHref(path)),
            });
            if (path === shownPath) node.setAttribute('aria-current', 'true');
            return el('li', {}, node);
          }),
        );
      }
      if (found === 0) note.textContent = 'No file matches';
      else note.textContent = cut ? 'Not all files are listed' : '';
    };
    fill();
    const search = el('input', {
      type: 'search',
      class: 'mdf-file-search',
      'aria-label': 'Search the files',
      placeholder: 'Search the files',
      autocomplete: 'off',
    });
    search.value = fileQuery;
    search.addEventListener('input', () => {
      fileQuery = search.value.trim();
      fill();
    });
    const many = state.folders.reduce((sum, f) => sum + f.files.length, 0) > SEARCH_FROM;
    if (!many && fileQuery) {
      fileQuery = '';
      fill();
    }
    return [
      ...(many ? [search] : []),
      ...lists.flatMap(({ folder, list }) => {
        const { name } = splitPath(folder.path);
        return [
          el(
            'div',
            { class: 'mdf-folder' },
            el('h3', { title: folder.path }, name),
            button({
              icon: 'close',
              name: `Close the folder ${name}`,
              class: 'mdf-icon-button',
              onClick: () => send(closeFolderHref(folder.path)),
            }),
          ),
          list,
        ];
      }),
      note,
    ];
  }

  function drawBar(): void {
    const toggle = (id: string, text: string, name: 'write' | 'pin'): HTMLElement | undefined => {
      const item = find(id);
      if (!item) return undefined;
      const on = item.value === true;
      return button({
        icon: name,
        text,
        title: item.command && `:MDView ${item.command}`,
        pressed: on,
        onClick: () => set(id, !on),
      });
    };
    const outlineButton = button({
      icon: 'outline',
      name: 'Outline',
      class: 'mdf-icon-button',
      pressed: outlineOpen,
      onClick: () => showOutline(!outlineOpen),
    });
    outlineButton.dataset.outline = '';
    refill(tools, [
      toggle('edit_blocks', 'Edit', 'write'),
      el('span', { class: 'mdf-gap' }),
      toggle('pin', 'Hold', 'pin'),
    ]);
    refill(end, [outlineButton]);
  }

  // The switch "Rendered | Source" and the "Copy" button exist already, at the
  // lower edge of the plain preview; here they stand over the document.
  const viewSlot = el('span', { class: 'mdf-slot' });
  const tools = el('span', { class: 'mdf-tools' });
  const copySlot = el('span', { class: 'mdf-slot mdf-copy' });
  const end = el('span', { class: 'mdf-slot' });
  bar.append(viewSlot, tools, copySlot, end);
  const borrow = (): void => {
    const pick = (selector: string): HTMLElement[] =>
      Array.from(document.querySelectorAll<HTMLElement>(`body > ${selector}`));
    viewSlot.append(...pick('.mdview-view-switch'));
    copySlot.append(...pick('.mdview-copy-button'), ...pick('.mdview-copy-menu'));
  };
  const giveBack = (): void =>
    document.body.append(...Array.from(viewSlot.children), ...Array.from(copySlot.children));

  // ---- the outline ------------------------------------------------------------

  let entries: { heading: HeadingInfo; node: HTMLElement }[] = [];
  function drawOutline(): void {
    outline.hidden = !shown || !outlineOpen;
    if (outline.hidden) return;
    entries = headings(container).map(heading => {
      const node = button({
        text: heading.text || '(untitled)',
        class: 'mdf-heading',
        onClick: () => {
          // Looked up now: the document may have been rendered since.
          const now = headings(container)[heading.index];
          if (now) scrollToBlock(container, now.el);
          if (narrow.matches) showOutline(false);
        },
      });
      node.style.setProperty('--level', String(Math.min(heading.level - 1, 4)));
      return { heading, node };
    });
    const facts = factsOf(deps.text());
    const fact = (name: string, value: string): HTMLElement[] => [
      el('dt', {}, name),
      el('dd', {}, value),
    ];
    refill(outline, [
      el(
        'div',
        { class: 'mdf-panel-head' },
        el('h2', {}, 'On this page'),
        button({
          icon: 'close',
          name: 'Close the outline',
          class: 'mdf-icon-button',
          onClick: () => showOutline(false),
        }),
      ),
      entries.length > 0
        ? el('ul', { class: 'mdf-headings' }, ...entries.map(e => el('li', {}, e.node)))
        : el('p', { class: 'mdf-empty' }, 'No headings'),
      el('h3', {}, 'This file'),
      el(
        'dl',
        {},
        ...fact('Words', facts.words.toLocaleString('en')),
        ...fact('Lines', facts.lines.toLocaleString('en')),
        ...(facts.tasks > 0 ? fact('Tasks', `${facts.done} of ${facts.tasks} done`) : []),
      ),
    ]);
    markHeading();
  }

  function markHeading(): void {
    if (outline.hidden || entries.length === 0) return;
    const top = container.getBoundingClientRect().top + 24;
    let at = 0;
    entries.forEach((entry, i) => {
      if (entry.heading.el.getBoundingClientRect().top <= top) at = i;
    });
    entries.forEach((entry, i) => {
      if (i === at) entry.node.setAttribute('aria-current', 'true');
      else entry.node.removeAttribute('aria-current');
    });
  }
  let marking = 0;
  container.addEventListener(
    'scroll',
    () => {
      if (!shown || outline.hidden || marking) return;
      marking = requestAnimationFrame(() => {
        marking = 0;
        markHeading();
      });
    },
    { passive: true },
  );

  // ---- the status bar ---------------------------------------------------------

  function drawStatus(): void {
    const field = (
      text: string,
      onClick: () => void,
      title?: string,
      mark?: HTMLElement,
    ): HTMLElement => {
      const node = button({ text, title, class: 'mdf-status-field', onClick });
      if (mark) node.prepend(mark);
      return node;
    };
    const follow = find('follow');
    const lang = find('browser.display_lang');
    const style = find('browser.theme');
    const zoom = find('browser.zoom');
    const shownBuffer = groups.flatMap(g => (g.current ? g.buffers : [])).find(b => b.current);
    const buf = shownBuffer ?? buffers.find(b => b.current);
    const dot = el('i', { class: `mdf-dot mdf-dot-${answer}`, 'aria-hidden': 'true' });
    refill(status, [
      field(answerText[answer], () => showSide(true, 'session'), undefined, dot),
      follow &&
        field(
          `Scrolling along: ${follow.value === true ? 'on' : 'off'}`,
          () => set('follow', follow.value !== true),
          ':MDView sync',
        ),
      buf &&
        !deps.app &&
        el('span', { class: 'mdf-status-text' }, buf.modified ? 'Unsaved changes' : 'Saved'),
      el('span', { class: 'mdf-gap' }),
      lang &&
        field(`Language: ${valueText(lang.id, String(lang.value))}`, () =>
          showSide(true, 'language'),
        ),
      style &&
        zoom &&
        field(
          `${valueText(style.id, String(style.value))}, ${Math.round(Number(zoom.value) * 100)}%`,
          () => showSide(true, 'view'),
        ),
    ]);
  }

  function refresh(): void {
    if (!shown) return;
    if (known) options.update(known);
    drawSide();
    drawBar();
    drawStatus();
  }

  function ask(): void {
    answer = 'asking';
    refresh();
    send(SETTINGS_LIST_HREF);
  }

  // ---- keys and widths ----------------------------------------------------------

  const within = (part: HTMLElement): boolean => part.contains(document.activeElement);
  const onKey = (ev: KeyboardEvent): void => {
    if (ev.defaultPrevented || ev.isComposing) return;
    if ((ev.ctrlKey || ev.metaKey) && !ev.shiftKey && !ev.altKey && ev.key.toLowerCase() === 'k') {
      // In a text that is being written it may mean something else.
      if ((ev.target as Element | null)?.closest?.('textarea, [contenteditable]')) return;
      ev.preventDefault();
      palette.open();
      return;
    }
    if (ev.key !== 'Escape') return;
    // A panel that lies over the document closes; one beside it stays.
    if (narrow.matches && sideOpen && (within(side) || within(rail))) {
      const at = panels.indexOf(arrangement.panel);
      showSide(false);
      rail.querySelectorAll('button')[at]?.focus();
    } else if (medium.matches && outlineOpen && (within(outline) || within(bar))) {
      showOutline(false);
    }
  };
  const onWidth = (): void => {
    sideOpen = arrangement.side && !narrow.matches;
    outlineOpen = arrangement.outline && !medium.matches;
    drawRail();
    drawSide();
    drawOutline();
    drawBar();
  };
  // A press on the document closes what lies over it.
  const onPress = (): void => {
    if (narrow.matches && sideOpen) showSide(false);
    if (medium.matches && outlineOpen) showOutline(false);
  };

  let settling: ReturnType<typeof setTimeout> | undefined;
  return {
    show() {
      if (shown) return;
      shown = true;
      const top = container.scrollTop;
      document.body.classList.add('mdview-framed');
      // Before the bars, which stand before the document.
      document.body.prepend(head);
      container.before(rail, side, bar);
      container.after(outline, status);
      container.setAttribute('role', 'main');
      container.tabIndex = 0;
      borrow();
      showWide(arrangement.wide);
      drawHead();
      onWidth();
      drawStatus();
      document.addEventListener('keydown', onKey);
      container.addEventListener('pointerdown', onPress);
      medium.addEventListener('change', onWidth);
      narrow.addEventListener('change', onWidth);
      container.scrollTop = top;
      if (answer !== 'ended') ask();
    },
    hide() {
      if (!shown) return;
      shown = false;
      clearTimeout(waiting);
      const top = container.scrollTop;
      options.close();
      giveBack();
      for (const part of [head, rail, side, bar, outline, status]) part.remove();
      document.body.classList.remove('mdview-framed', 'mdview-wide');
      container.removeAttribute('role');
      container.removeAttribute('tabindex');
      document.removeEventListener('keydown', onKey);
      container.removeEventListener('pointerdown', onPress);
      medium.removeEventListener('change', onWidth);
      narrow.removeEventListener('change', onWidth);
      container.scrollTop = top;
    },
    settings(next) {
      known = next;
      clearTimeout(waiting);
      answer = 'yes';
      refresh();
    },
    groups(next) {
      groups = next || [];
      refresh();
    },
    buffers(next) {
      buffers = next || [];
      refresh();
    },
    app(next) {
      const first = app === null;
      app = next;
      // A folder was opened and no file yet: here is where they are.
      if (first && shown && next.start && next.folders.length > 0 && !narrow.matches) {
        showSide(true, 'files');
      }
      refresh();
    },
    rendered() {
      // Every keystroke renders; the outline may follow a moment later.
      clearTimeout(settling);
      settling = setTimeout(() => {
        if (!shown) return;
        drawHead();
        drawOutline();
        drawSide();
      }, 150);
    },
    ended() {
      clearTimeout(waiting);
      answer = 'ended';
      refresh();
    },
  };
}
