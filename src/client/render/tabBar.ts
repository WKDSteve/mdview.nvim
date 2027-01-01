// src/client/render/tabBar.ts
//
// The bars of Neovim tabs and buffers at the top of the preview:
//   * the tab bar    (browser.tab_bar,    :MDView tabbar)    — the tabpages
//   * the buffer bar (browser.buffer_bar, :MDView bufferbar) — the listed buffers
//   * the group bar  (browser.group_bar,  :MDView groupbar)  — each tabpage with
//     its buffers
// Neovim sends the lists as the `tabs`, `buffers` and `groups` fields of a
// control message; a click asks Neovim to switch, through the /nav bridge, as
// "mdview-tab:<tab>", "mdview-tab:b<buf>" or "mdview-tab:<tab>/<buf>". A bar
// never marks an entry current by itself: it shows what Neovim reports, so a
// switch Neovim refused leaves it where it was. Each buffer has a × next to
// it: "mdview-tab:close:<buf>", or, for a buffer with unsaved changes and only
// after a second click, "mdview-tab:discard:<buf>". A buffer is moved by
// dragging it or with Alt+Arrow keys (render/barReorder); Ctrl+Arrow keys
// switch to the previous / next buffer of the current tab (render/barSwitch).
//
// The group bar starts with a fixed column that does not scroll with it: the
// case icon ("mdview-tab:files:case", only with browser.case_dir set) above
// the file explorer icon (FILES_HREF), both opening render/filePicker.
//
// It is navigation, not an ARIA tablist (there are no tab panels): a <nav>
// with plain buttons in the Tab order, the current one with aria-current. Each
// bar is one row that scrolls sideways when its entries do not fit; the rows
// stack in a fixed order (tabs, buffers, groups) above the document.

import { flipBar, installReorder } from './barReorder';

export interface TabEntry {
  /** Neovim's tabpage handle: what a click sends back. */
  id: number;
  /** The tab number as `:tabnext` counts it. */
  nr: number;
  name: string;
  /** The tab shows something the preview can show. */
  md: boolean;
  current: boolean;
}

/** The colors the stylesheet has for groups (`[data-group-color='1'..'8']`). */
export const GROUP_COLORS = 8;
export const MAX_GROUP_LABEL = 120;

/** The group a buffer belongs to: open files that belong together share a color. */
export interface BufGroup {
  /** What the group is called: in the title and the accessible name, so color is never the only sign. */
  label: string;
  /** 1..GROUP_COLORS; the stylesheet turns it into a color. */
  color: number;
}

/**
 * The `group` of a buffer or open file, or undefined when it is missing or
 * broken (an older Neovim side never sends it). Only a number and a text
 * pass: both are set as text or as a data attribute, never as markup or CSS.
 */
export function parseBufGroup(raw: unknown): BufGroup | undefined {
  if (typeof raw !== 'object' || raw === null) return undefined;
  const { label, color } = raw as Record<string, unknown>;
  if (typeof label !== 'string' || label === '') return undefined;
  if (typeof color !== 'number' || !Number.isInteger(color)) return undefined;
  if (color < 1 || color > GROUP_COLORS) return undefined;
  return { label: label.slice(0, MAX_GROUP_LABEL), color };
}

/** The sentence a group adds to a title or an accessible name. */
export function groupText(group: BufGroup): string {
  return `group: ${group.label}`;
}

export interface BufEntry {
  /** Neovim's buffer number: what a click sends back. */
  id: number;
  name: string;
  /** Something the preview can show. */
  md: boolean;
  /** Unsaved changes. */
  modified: boolean;
  /** Unsaved changes and the file changed on disk, so Neovim did not reload it. */
  stale?: boolean;
  /** In front: of the current window (buffer bar), of the tab's window (group bar). */
  current: boolean;
  /** Which group it belongs to; only with two groups or more open. */
  group?: BufGroup;
}

export interface GroupEntry {
  /** Neovim's tabpage handle. */
  id: number;
  nr: number;
  current: boolean;
  buffers: BufEntry[];
}

export const TAB_HREF_PREFIX = 'mdview-tab:';
export const TAB_REFRESH_HREF = `${TAB_HREF_PREFIX}refresh`;
/** The button of a "Neovim is busy" message (render/toast.ts): leave the mode, redo the request. */
export const TAB_ACT_NORMAL_HREF = `${TAB_HREF_PREFIX}act:normal`;
/** "Open…" of the buffer bar and the explorer icon of the group bar: ask Neovim for the files of its cwd (render/filePicker). */
export const FILES_HREF = `${TAB_HREF_PREFIX}files`;
/** The case icon of the group bar: the file explorer in browser.case_dir. */
export const CASE_FILES_HREF = `${TAB_HREF_PREFIX}files:case`;
export const MAX_TABS = 100;
export const MAX_BUFS = 200;
export const MAX_TAB_NAME = 120;

const ON_CLASS = 'mdview-tabbar-on';

/** The bars, in the order they stack. */
const BARS = [
  { id: 'mdview-tabbar', label: 'Neovim tabs' },
  { id: 'mdview-bufferbar', label: 'Neovim buffers' },
  { id: 'mdview-groupbar', label: 'Neovim tabs and their buffers' },
] as const;
type BarId = (typeof BARS)[number]['id'];

function isPositiveInt(v: unknown): v is number {
  return typeof v === 'number' && Number.isInteger(v) && v > 0;
}

/**
 * The `tabs` field of a control message: a list of entries (broken ones
 * skipped, at most MAX_TABS), `false` to remove the bar, or undefined when the
 * field is missing or of the wrong type.
 */
export function parseTabs(raw: unknown): TabEntry[] | false | undefined {
  if (raw === false) return false;
  if (!Array.isArray(raw)) return undefined;
  const out: TabEntry[] = [];
  for (const item of raw) {
    if (out.length >= MAX_TABS) break;
    if (typeof item !== 'object' || item === null) continue;
    const { id, nr, name, md, current } = item as Record<string, unknown>;
    if (!isPositiveInt(id) || !isPositiveInt(nr) || typeof name !== 'string') continue;
    out.push({
      id,
      nr,
      name: name.slice(0, MAX_TAB_NAME),
      md: md === true,
      current: current === true,
    });
  }
  return out;
}

function parseBufList(raw: unknown[]): BufEntry[] {
  const out: BufEntry[] = [];
  for (const item of raw) {
    if (out.length >= MAX_BUFS) break;
    if (typeof item !== 'object' || item === null) continue;
    const { id, name, md, modified, stale, current, group } = item as Record<string, unknown>;
    if (!isPositiveInt(id) || typeof name !== 'string') continue;
    const parsed = parseBufGroup(group);
    out.push({
      id,
      name: name.slice(0, MAX_TAB_NAME),
      md: md === true,
      modified: modified === true,
      ...(stale === true ? { stale: true } : {}),
      current: current === true,
      ...(parsed ? { group: parsed } : {}),
    });
  }
  return out;
}

/** The `buffers` field: like `parseTabs`, at most MAX_BUFS. */
export function parseBuffers(raw: unknown): BufEntry[] | false | undefined {
  if (raw === false) return false;
  if (!Array.isArray(raw)) return undefined;
  return parseBufList(raw);
}

/** The `groups` field: like `parseTabs`, each with its buffers. */
export function parseGroups(raw: unknown): GroupEntry[] | false | undefined {
  if (raw === false) return false;
  if (!Array.isArray(raw)) return undefined;
  const out: GroupEntry[] = [];
  for (const item of raw) {
    if (out.length >= MAX_TABS) break;
    if (typeof item !== 'object' || item === null) continue;
    const { id, nr, current, buffers } = item as Record<string, unknown>;
    if (!isPositiveInt(id) || !isPositiveInt(nr)) continue;
    out.push({
      id,
      nr,
      current: current === true,
      buffers: Array.isArray(buffers) ? parseBufList(buffers) : [],
    });
  }
  return out;
}

/** The href a click on the tab with Neovim handle `id` sends to /nav. */
export function tabHref(id: number): string {
  return `${TAB_HREF_PREFIX}${id}`;
}

/** The href a click on buffer `buf` of the buffer bar sends. */
export function bufferHref(buf: number): string {
  return `${TAB_HREF_PREFIX}b${buf}`;
}

/** The href the × of buffer `buf` sends: close it (refused with unsaved changes). */
export function closeHref(buf: number): string {
  return `${TAB_HREF_PREFIX}close:${buf}`;
}

/** The href the confirmed "Discard?" of buffer `buf` sends: close it, changes lost. */
export function discardHref(buf: number): string {
  return `${TAB_HREF_PREFIX}discard:${buf}`;
}

/** The href a click on buffer `buf` of tab `tab` in the group bar sends. */
export function groupHref(tab: number, buf: number): string {
  return `${TAB_HREF_PREFIX}${tab}/${buf}`;
}

/** The bar `id`, made and put in its place above the document if missing. */
function bar(doc: Document, id: BarId, onPick: (href: string) => void): HTMLElement {
  const existing = doc.getElementById(id);
  if (existing) return existing;
  const spec = BARS.find(b => b.id === id)!;
  const nav = doc.createElement('nav');
  nav.id = id;
  nav.className = 'mdview-tabbar';
  nav.setAttribute('aria-label', spec.label);
  nav.addEventListener('click', event => {
    const button = (event.target as Element | null)?.closest?.('button[data-href]');
    if (!button || !nav.contains(button)) return;
    if (button.getAttribute('aria-current') === 'true') return;
    const href = closeClick(button);
    if (href) onPick(href);
  });
  if (id !== 'mdview-tabbar') installReorder(nav, onPick);
  // After the bars that come before it, before the document.
  const order = BARS.findIndex(b => b.id === id);
  // (The head of the frame, if it is shown, stays above all bars.)
  let after: Element | null = doc.getElementById('mdview-frame-head');
  for (const before of BARS.slice(0, order)) {
    after = doc.getElementById(before.id) ?? after;
  }
  if (after) after.after(nav);
  else doc.body.prepend(nav);
  return nav;
}

function remove(doc: Document, id: BarId): void {
  doc.getElementById(id)?.remove();
  if (!BARS.some(b => doc.getElementById(b.id))) doc.body.classList.remove(ON_CLASS);
}

function entryButton(
  doc: Document,
  href: string,
  name: string,
  opts: {
    md: boolean;
    current: boolean;
    nr?: number;
    modified?: boolean;
    stale?: boolean;
    group?: BufGroup;
  },
): HTMLButtonElement {
  const button = doc.createElement('button');
  button.type = 'button';
  button.dataset.href = href;
  let title = name;
  if (opts.modified) title += ' (modified)';
  if (opts.stale) title += ' (changed on disk, not reloaded because of unsaved changes)';
  if (!opts.md) title += ' (not shown in the preview)';
  if (opts.group) title += ` (${groupText(opts.group)})`;
  button.title = title;
  if (opts.group) button.dataset.groupColor = String(opts.group.color);
  if (!opts.md) button.classList.add('mdview-tab-other');
  if (opts.current) button.setAttribute('aria-current', 'true');
  if (opts.nr !== undefined) {
    const nr = doc.createElement('span');
    nr.className = 'mdview-tab-nr';
    nr.textContent = String(opts.nr);
    button.append(nr, ' ');
  }
  const label = doc.createElement('span');
  label.className = 'mdview-tab-name';
  label.textContent = name;
  button.append(label);
  if (opts.group) {
    // The group's name for a screen reader (the title is only a description).
    const group = doc.createElement('span');
    group.className = 'mdview-sr-only';
    group.textContent = `, ${groupText(opts.group)}`;
    button.append(group);
  }
  if (opts.modified) {
    // A dot, as editors mark unsaved changes: a "+" read as a button.
    const dot = doc.createElement('span');
    dot.className = 'mdview-tab-modified';
    dot.textContent = '●';
    dot.setAttribute('aria-hidden', 'true');
    button.append(' ', dot);
  }
  if (opts.stale) {
    // The visible mark that the file moved on without this buffer.
    const mark = doc.createElement('span');
    mark.className = 'mdview-tab-stale';
    mark.textContent = '⚠';
    mark.setAttribute('aria-hidden', 'true');
    button.append(' ', mark);
  }
  return button;
}

/** How long an armed "Discard?" waits for the second click. */
export const DISCARD_ARM_MS = 4000;

/**
 * A buffer of the buffer or group bar: its button and, next to it (a button
 * cannot hold another), the × that closes it. With unsaved changes the × asks
 * first: the first click arms it ("Discard?"), the second discards them.
 */
function bufferItem(doc: Document, entry: HTMLButtonElement, buf: BufEntry): HTMLElement {
  const item = doc.createElement('span');
  item.className = 'mdview-bufitem';
  item.dataset.buf = String(buf.id);
  item.append(entry, closeButton(doc, buf));
  return item;
}

/** The × that closes `buf`, here and in the file dialog (render/filePicker). */
export function closeButton(
  doc: Document,
  buf: Pick<BufEntry, 'id' | 'name' | 'modified'>,
): HTMLButtonElement {
  const close = doc.createElement('button');
  close.type = 'button';
  close.className = 'mdview-tab-close';
  close.textContent = '×';
  if (buf.modified) {
    close.dataset.href = discardHref(buf.id);
    close.dataset.confirm = '';
    close.title = `Close ${buf.name} and discard its unsaved changes (click twice)`;
    close.setAttribute('aria-label', `Close ${buf.name}, discarding its unsaved changes`);
  } else {
    close.dataset.href = closeHref(buf.id);
    close.title = `Close ${buf.name}`;
    close.setAttribute('aria-label', `Close ${buf.name}`);
  }
  return close;
}

/**
 * What a click on a `closeButton` sends, or undefined when it only armed the
 * "Discard?" of unsaved changes.
 */
export function closeClick(button: Element): string | undefined {
  if (button.hasAttribute('data-confirm') && !armed(button)) return undefined;
  return button.getAttribute('data-href') ?? undefined;
}

/** Arm a "Discard?" button, or tell whether it already is (then it may go). */
function armed(button: Element): boolean {
  if (button.classList.contains('mdview-tab-close-armed')) return true;
  const label = button.getAttribute('aria-label') ?? '';
  button.classList.add('mdview-tab-close-armed');
  button.textContent = 'Discard?';
  button.setAttribute('aria-label', `${label}: click again to confirm`);
  button.ownerDocument.defaultView?.setTimeout(() => {
    if (!button.isConnected) return;
    button.classList.remove('mdview-tab-close-armed');
    button.textContent = '×';
    button.setAttribute('aria-label', label);
  }, DISCARD_ARM_MS);
  return false;
}

/** "Open…": the last entry of the buffer bar. */
function openButton(doc: Document): HTMLButtonElement {
  const button = doc.createElement('button');
  button.type = 'button';
  button.className = 'mdview-tab-open';
  button.dataset.href = FILES_HREF;
  button.textContent = 'Open…';
  button.title = "Open a file from Neovim's working directory";
  button.setAttribute('aria-haspopup', 'dialog');
  return button;
}

const SVG_NS = 'http://www.w3.org/2000/svg';

/** A 24×24 line icon drawn in the text color, hidden from assistive technology. */
function icon(doc: Document, paths: string[]): SVGSVGElement {
  const svg = doc.createElementNS(SVG_NS, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  svg.setAttribute('focusable', 'false');
  for (const d of paths) {
    const path = doc.createElementNS(SVG_NS, 'path');
    path.setAttribute('d', d);
    svg.append(path);
  }
  return svg;
}

/** A briefcase: the case folder. */
const CASE_ICON = [
  'M9 6V4.5A1.5 1.5 0 0 1 10.5 3h3A1.5 1.5 0 0 1 15 4.5V6',
  'M3.5 6h17a1 1 0 0 1 1 1v11a2 2 0 0 1-2 2h-15a2 2 0 0 1-2-2V7a1 1 0 0 1 1-1Z',
  'M2.5 12h19',
];
/** An open folder: the file explorer. */
const FOLDER_ICON = [
  'M3 19V6a2 2 0 0 1 2-2h4l2 2h7a2 2 0 0 1 2 2v2',
  'M3 19l2.6-7.4A1 1 0 0 1 6.5 11H21a1 1 0 0 1 .95 1.3L19.6 18.6a2 2 0 0 1-1.9 1.4H4a1 1 0 0 1-1-1Z',
];

function iconButton(doc: Document, href: string, paths: string[], name: string): HTMLButtonElement {
  const button = doc.createElement('button');
  button.type = 'button';
  button.className = 'mdview-tab-icon';
  button.dataset.href = href;
  button.title = name;
  button.setAttribute('aria-label', name);
  button.setAttribute('aria-haspopup', 'dialog');
  button.append(icon(doc, paths));
  return button;
}

/** Two circular arrows: bring every preview up to date. */
const SYNC_ICON = [
  'M20 11A8 8 0 0 0 6.3 6.3L3 9.5',
  'M3 4v5.5h5.5',
  'M4 13a8 8 0 0 0 13.7 4.7L21 14.5',
  'M21 20v-5.5h-5.5',
];

/** The href the Sync button sends. */
export const SYNC_HREF = `${TAB_HREF_PREFIX}sync`;

/** "Sync": no dialog, unlike the icons next to it. */
function syncButton(doc: Document): HTMLButtonElement {
  const name = 'Sync: reload changed files and refresh every preview';
  const button = iconButton(doc, SYNC_HREF, SYNC_ICON, name);
  button.classList.add('mdview-tab-sync');
  button.removeAttribute('aria-haspopup');
  return button;
}

/**
 * The fixed column at the start of the group bar: the case icon (with a case
 * folder) above the file explorer icon, and next to them the Sync button.
 */
function groupTools(doc: Document, caseDir: string | false): HTMLElement {
  const tools = doc.createElement('div');
  tools.className = 'mdview-bar-tools';
  if (caseDir) {
    tools.append(
      iconButton(doc, CASE_FILES_HREF, CASE_ICON, `Open a file from the case folder ${caseDir}`),
    );
  }
  tools.append(iconButton(doc, FILES_HREF, FOLDER_ICON, 'Open a file (file explorer)'));
  const column = doc.createElement('div');
  column.className = 'mdview-bar-tools';
  tools.className = 'mdview-bar-tools-stack';
  column.append(tools, syncButton(doc));
  return column;
}

/** Put `children` into bar `id`, keeping the keyboard focus on the same entry. */
function fill(doc: Document, nav: HTMLElement, children: HTMLElement[]): void {
  const focused = nav.contains(doc.activeElement)
    ? doc.activeElement?.getAttribute('data-href')
    : null;
  nav.replaceChildren(...children);
  doc.body.classList.add(ON_CLASS);
  // Keyboard users keep their place across the rebuild a switch causes.
  if (focused) {
    Array.from(nav.querySelectorAll<HTMLButtonElement>('button[data-href]'))
      .find(b => b.dataset.href === focused)
      ?.focus({ preventScroll: true });
  }
  const current = nav.querySelector('button[aria-current="true"]');
  // Only the bar scrolls: #mdview-root is the page's scroll viewport, the
  // body does not scroll.
  current?.scrollIntoView?.({ block: 'nearest', inline: 'nearest' });
  // After the scroll: the buffers glide from where they stood before a move.
  flipBar(nav);
}

/**
 * Show `tabs` (or, for `false` or an empty list, remove the bar). `onPick` gets
 * the handle of a clicked tab that is not the current one.
 */
export function applyTabs(
  tabs: TabEntry[] | false,
  onPick: (id: number) => void,
  doc: Document = document,
): void {
  if (tabs === false || tabs.length === 0) {
    remove(doc, 'mdview-tabbar');
    return;
  }
  const nav = bar(doc, 'mdview-tabbar', href => {
    const id = Number(href.slice(TAB_HREF_PREFIX.length));
    if (isPositiveInt(id)) onPick(id);
  });
  const buttons = tabs.map(tab => {
    const button = entryButton(doc, tabHref(tab.id), tab.name, tab);
    button.dataset.tab = String(tab.id);
    return button;
  });
  fill(doc, nav, buttons);
}

/**
 * Show `buffers` in the buffer bar (or remove it). `onPick` gets the href of a
 * clicked buffer that is not the current one.
 */
export function applyBuffers(
  buffers: BufEntry[] | false,
  onPick: (href: string) => void,
  doc: Document = document,
): void {
  if (buffers === false || buffers.length === 0) {
    remove(doc, 'mdview-bufferbar');
    return;
  }
  const nav = bar(doc, 'mdview-bufferbar', onPick);
  const items = buffers.map(buf => {
    const button = entryButton(doc, bufferHref(buf.id), buf.name, buf);
    button.dataset.buf = String(buf.id);
    return bufferItem(doc, button, buf);
  });
  fill(doc, nav, [...items, openButton(doc)]);
}

/**
 * Show `groups` in the group bar (or remove it): first the fixed column of
 * the case icon (only with `caseDir`, the case folder's label) and the file
 * explorer icon, then per tab its number, which switches to the tab, then its
 * buffers. In the current tab the buffer in front is current; in the others it
 * is only marked as the one in front.
 */
export function applyGroups(
  groups: GroupEntry[] | false,
  onPick: (href: string) => void,
  doc: Document = document,
  caseDir: string | false = false,
): void {
  if (groups === false || groups.length === 0) {
    remove(doc, 'mdview-groupbar');
    return;
  }
  const nav = bar(doc, 'mdview-groupbar', onPick);
  const boxes = groups.map(group => {
    const box = doc.createElement('div');
    box.className = 'mdview-tabgroup';
    box.setAttribute('role', 'group');
    box.setAttribute('aria-label', `Tab ${group.nr}`);
    box.dataset.tab = String(group.id);
    if (group.current) box.classList.add('mdview-tabgroup-current');
    const head = doc.createElement('button');
    head.type = 'button';
    head.className = 'mdview-tabgroup-nr';
    head.dataset.href = tabHref(group.id);
    head.textContent = String(group.nr);
    head.title = `Tab ${group.nr}`;
    if (group.current) head.setAttribute('aria-current', 'true');
    box.append(head);
    for (const buf of group.buffers) {
      const button = entryButton(doc, groupHref(group.id, buf.id), buf.name, {
        md: buf.md,
        modified: buf.modified,
        stale: buf.stale,
        current: group.current && buf.current,
        group: buf.group,
      });
      button.dataset.buf = String(buf.id);
      if (!group.current && buf.current) button.classList.add('mdview-tab-front');
      box.append(bufferItem(doc, button, buf));
    }
    return box;
  });
  fill(doc, nav, [groupTools(doc, caseDir), ...boxes]);
}
