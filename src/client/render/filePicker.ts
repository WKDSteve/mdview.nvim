// src/client/render/filePicker.ts
//
// The file explorer ("Open…" of the buffer bar, the explorer and case icons of
// the group bar): the files under a folder, in a modal <dialog> with a search
// field. The button asks Neovim for the list ("mdview-tab:files" for its cwd,
// "mdview-tab:files:case" for browser.case_dir); Neovim answers with the
// `files` field of a control message. The folder field above the list asks
// for another folder ("mdview-tab:files:dir:<dir>", percent-encoded; Neovim
// expands `~` and takes a relative one from the folder shown). Two buttons
// above it go to Neovim's cwd ("mdview-tab:files") and to the folder of the
// document this page shows ("mdview-tab:files:doc"); which folders these are
// Neovim says with the list (`places`) and again when it changes
// (`filePlaces`). A pick sends
// "mdview-tab:open:<path>" (path relative to the folder, percent-encoded); a
// ":<where>" after it says where (OPEN_WHERE), a last ":bg" in the background.
// Neovim opens only what it offered, so the page never names an arbitrary file.
//
// Each row has its file name and at its right end a button for each place: a
// new tab, a split, or the current window (what the name does too). The same
// for all of them, and for Enter in the search field (the first match):
//   click              open it there; Neovim switches to it and the preview
//                      follows; the dialog closes
//   Shift+click        open it there in the background: Neovim and the preview
//                      stay where they are; the dialog stays open
//   Ctrl or Cmd+click  as a click, but the dialog stays open
// The row of a file opened with the dialog kept open is marked.
//
// A file that is open in Neovim as a buffer has a red × before those buttons:
// the × of the bars (tabBar's closeButton, with its "Discard?" for unsaved
// changes). It closes the buffer; the dialog stays open. Which files are open
// Neovim says in the field `openFiles`, after the list and whenever it changes;
// it changes only the × of the rows, so the search, the scroll position, the
// focus and an armed "Discard?" stay.
//
// A native modal dialog: the browser makes the page inert, keeps the focus in
// it, closes it on Esc and gives the focus back to "Open…". `closedby="any"`
// adds a click on the backdrop, with a fallback where it is missing.

import {
  FILES_HREF,
  TAB_HREF_PREFIX,
  closeButton,
  closeClick,
  groupText,
  parseBufGroup,
  type BufGroup,
} from './tabBar';

export { FILES_HREF } from './tabBar';
export const OPEN_HREF_PREFIX = `${TAB_HREF_PREFIX}open:`;
export const DOC_FILES_HREF = `${TAB_HREF_PREFIX}files:doc`;
export const DIR_HREF_PREFIX = `${TAB_HREF_PREFIX}files:dir:`;
export const MAX_FILES = 2000;
export const MAX_PATH = 1000;
/** At most this many matches are shown; the search narrows the rest. */
export const MAX_SHOWN = 200;

/** Where a file can be opened; the order of the row's buttons. */
export const OPEN_WHERE = [
  { id: 'tab', label: 'Tab', title: 'Open in a new tab' },
  { id: 'split', label: 'Split', title: 'Open in a split of the current window' },
  { id: 'buffer', label: 'Buffer', title: 'Open as a buffer in the current window' },
] as const;
/** What the modifiers do, after the title of every button that opens a file. */
const MODIFIERS = 'Shift: in the background, Ctrl/Cmd: keep this list open';
export type OpenWhere = (typeof OPEN_WHERE)[number]['id'];

const DIALOG_ID = 'mdview-filepicker';

/** A file of the list that is open in Neovim. */
export interface OpenFile {
  /** A path of the list. */
  path: string;
  /** Neovim's buffer number: what the × sends back. */
  id: number;
  /** Unsaved changes. */
  modified: boolean;
  /** The group it belongs to, as in the bars (same color). */
  group?: BufGroup;
}

/** The `openFiles` field: the open files of the list of `cwd`, all of them. */
export interface OpenFiles {
  cwd: string;
  open: OpenFile[];
}

/** What the two buttons above the list stand for (labels, not paths to send). */
export interface FilePlaces {
  /** Neovim's cwd. */
  cwd: string;
  /** The folder of the document this page shows, or null: there is none. */
  doc: string | null;
  /** Why there is none. */
  why: string;
  /** The list shown is that of the cwd. */
  cwdListed: boolean;
  /** The list shown is that of the document's folder. */
  docListed: boolean;
  /** Both are one folder. */
  same: boolean;
}

export interface FileList {
  /** The cwd as Neovim shows it (`~/notes`): only a label. */
  cwd: string;
  /** Relative, `/`-separated paths. */
  list: string[];
  /** Neovim stopped before the end (a very large directory). */
  truncated: boolean;
  /** Missing from a Neovim side that does not know the two buttons. */
  places?: FilePlaces;
}

/** `files.places` or the `filePlaces` field, or undefined when it is not one. */
export function parsePlaces(raw: unknown): FilePlaces | undefined {
  if (typeof raw !== 'object' || raw === null) return undefined;
  const { cwd, doc, why, cwdListed, docListed, same } = raw as Record<string, unknown>;
  if (typeof cwd !== 'string') return undefined;
  const hasDoc = typeof doc === 'string';
  return {
    cwd: cwd.slice(0, MAX_PATH),
    doc: hasDoc ? doc.slice(0, MAX_PATH) : null,
    why: typeof why === 'string' ? why.slice(0, MAX_PATH) : '',
    cwdListed: cwdListed === true,
    docListed: hasDoc && docListed === true,
    same: hasDoc && same === true,
  };
}

function parseOpen(raw: unknown[]): OpenFile[] {
  const out: OpenFile[] = [];
  for (const item of raw) {
    if (out.length >= MAX_FILES) break;
    if (typeof item !== 'object' || item === null) continue;
    const { path, id, modified } = item as Record<string, unknown>;
    if (typeof path !== 'string' || typeof id !== 'number') continue;
    if (!Number.isInteger(id) || id <= 0) continue;
    const group = parseBufGroup((item as Record<string, unknown>).group);
    out.push({ path, id, modified: modified === true, ...(group ? { group } : {}) });
  }
  return out;
}

/** The `openFiles` field of a control message, or undefined when it is not one. */
export function parseOpenFiles(raw: unknown): OpenFiles | undefined {
  if (typeof raw !== 'object' || raw === null) return undefined;
  const { cwd, open } = raw as Record<string, unknown>;
  if (typeof cwd !== 'string' || !Array.isArray(open)) return undefined;
  return { cwd: cwd.slice(0, MAX_PATH), open: parseOpen(open) };
}

/** The `files` field of a control message, or undefined when it is not one. */
export function parseFiles(raw: unknown): FileList | undefined {
  if (typeof raw !== 'object' || raw === null) return undefined;
  const { cwd, list, truncated, places } = raw as Record<string, unknown>;
  if (typeof cwd !== 'string' || !Array.isArray(list)) return undefined;
  const paths: string[] = [];
  for (const p of list) {
    if (paths.length >= MAX_FILES) break;
    if (typeof p === 'string' && p !== '' && p.length <= MAX_PATH) paths.push(p);
  }
  return {
    cwd: cwd.slice(0, MAX_PATH),
    list: paths,
    truncated: truncated === true,
    places: parsePlaces(places),
  };
}

/**
 * The href a pick of `path` sends to /nav; without `where` the current window,
 * with `background` nothing switches to it.
 */
export function openHref(path: string, where?: OpenWhere, background = false): string {
  return (
    OPEN_HREF_PREFIX +
    encodeURIComponent(path) +
    (where ? `:${where}` : '') +
    (background ? ':bg' : '')
  );
}

/** The href the folder field sends for `dir`: list that folder instead. */
export function dirHref(dir: string): string {
  return DIR_HREF_PREFIX + encodeURIComponent(dir);
}

/**
 * The paths that match `query`: every word of it somewhere in the path, case
 * ignored; those whose file name starts with the first word come first.
 */
export function match(list: string[], query: string): string[] {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  if (words.length === 0) return list;
  const hits = list.filter(p => {
    const l = p.toLowerCase();
    return words.every(w => l.includes(w));
  });
  const first = words[0];
  const head = (p: string) =>
    p
      .slice(p.lastIndexOf('/') + 1)
      .toLowerCase()
      .startsWith(first)
      ? 0
      : 1;
  return hits
    .map((p, i) => ({ p, i, h: head(p) }))
    .sort((a, b) => a.h - b.h || a.i - b.i)
    .map(x => x.p);
}

/** One of the two buttons: a name and, under it, the folder (see syncPlaces). */
function placeButton(doc: Document, place: 'cwd' | 'doc', name: string): HTMLButtonElement {
  const button = doc.createElement('button');
  button.type = 'button';
  button.dataset.place = place;
  const title = doc.createElement('span');
  title.className = 'mdview-filepicker-place-name';
  title.textContent = name;
  const folder = doc.createElement('span');
  folder.className = 'mdview-filepicker-place-folder';
  button.append(title, ' ', folder);
  return button;
}

/** The dialog, made on first use. */
function dialog(doc: Document, onPick: (href: string) => void): HTMLDialogElement {
  const existing = doc.getElementById(DIALOG_ID);
  if (existing instanceof HTMLDialogElement) return existing;
  const dlg = doc.createElement('dialog');
  dlg.id = DIALOG_ID;
  dlg.setAttribute('closedby', 'any');
  dlg.setAttribute('aria-labelledby', `${DIALOG_ID}-title`);

  const title = doc.createElement('h1');
  title.id = `${DIALOG_ID}-title`;
  title.textContent = 'Open a file';
  const where = doc.createElement('p');
  where.className = 'mdview-filepicker-cwd';

  const places = doc.createElement('div');
  places.className = 'mdview-filepicker-places';
  places.setAttribute('role', 'group');
  places.setAttribute('aria-label', 'Folder to list');
  places.hidden = true;
  places.append(
    placeButton(doc, 'cwd', 'Neovim\u2019s cwd'),
    placeButton(doc, 'doc', 'Folder of the document'),
  );
  places.addEventListener('click', event => {
    const button = (event.target as Element | null)?.closest?.('button[data-place]');
    if (!button || button.getAttribute('aria-disabled') === 'true') return;
    onPick(button.getAttribute('data-place') === 'doc' ? DOC_FILES_HREF : FILES_HREF);
  });

  // Another folder: Neovim lists it and answers with a new `files` field.
  const folder = doc.createElement('form');
  folder.className = 'mdview-filepicker-folder';
  const folderLabel = doc.createElement('label');
  folderLabel.htmlFor = `${DIALOG_ID}-folder`;
  folderLabel.textContent = 'Folder';
  const folderInput = doc.createElement('input');
  folderInput.type = 'text';
  folderInput.id = `${DIALOG_ID}-folder`;
  folderInput.name = 'folder';
  folderInput.autocomplete = 'off';
  folderInput.spellcheck = false;
  folderInput.enterKeyHint = 'go';
  const folderGo = doc.createElement('button');
  folderGo.type = 'submit';
  folderGo.textContent = 'Show';
  folder.append(folderLabel, folderInput, folderGo);
  folder.addEventListener('submit', event => {
    event.preventDefault();
    const dir = folderInput.value.trim();
    if (dir !== '') onPick(dirHref(dir));
  });

  const label = doc.createElement('label');
  label.htmlFor = `${DIALOG_ID}-search`;
  label.textContent = 'Search';
  const search = doc.createElement('input');
  search.type = 'search';
  search.id = `${DIALOG_ID}-search`;
  search.autocomplete = 'off';
  search.spellcheck = false;
  search.autofocus = true;

  const status = doc.createElement('p');
  status.className = 'mdview-filepicker-status';
  status.setAttribute('role', 'status');
  const list = doc.createElement('ul');
  list.className = 'mdview-filepicker-list';

  const form = doc.createElement('form');
  form.method = 'dialog';
  form.className = 'mdview-filepicker-close';
  const close = doc.createElement('button');
  close.type = 'submit';
  close.value = '';
  close.textContent = 'Close';
  form.append(close);

  dlg.append(title, where, places, folder, label, search, status, list, form);

  // Opens `button`'s file where it says, the way the modifiers of `event` say.
  const pick = (button: Element, event: MouseEvent | KeyboardEvent): void => {
    const where = OPEN_WHERE.find(w => w.id === button.getAttribute('data-where'))?.id;
    const background = event.shiftKey;
    const keep = background || event.ctrlKey || event.metaKey;
    if (!keep) dlg.close();
    onPick(openHref(button.getAttribute('data-path') ?? '', where, background));
    if (keep) markOpened(button, where, background);
  };
  // The second click of a double click on a × may find it gone and the file name
  // in its place: that must not open the file again.
  let closing = false;
  list.addEventListener('click', event => {
    const close = (event.target as Element | null)?.closest?.('button.mdview-tab-close');
    if (close) {
      closing = true;
      // The row changes when Neovim reports the buffer closed.
      const href = closeClick(close);
      if (href) onPick(href);
      return;
    }
    const button = (event.target as Element | null)?.closest?.('button[data-path]');
    if (!button || !list.contains(button)) return;
    const second = closing && event.detail > 1;
    closing = second;
    if (!second) pick(button, event);
  });
  search.addEventListener('input', () => render(dlg));
  // Enter in the search field is a click on the first match, with the same modifiers.
  search.addEventListener('keydown', event => {
    if (event.key !== 'Enter') return;
    event.preventDefault();
    const first = list.querySelector('button[data-path]');
    if (first) pick(first, event);
  });
  // Light dismiss where `closedby` is missing: a press and a release outside.
  if (!('closedBy' in HTMLDialogElement.prototype)) {
    const outside = (e: PointerEvent) => {
      const r = dlg.getBoundingClientRect();
      return e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom;
    };
    let pressedOutside = false;
    dlg.addEventListener('pointerdown', e => {
      pressedOutside = outside(e);
    });
    dlg.addEventListener('pointerup', e => {
      if (pressedOutside && outside(e)) dlg.close();
    });
  }
  doc.body.append(dlg);
  return dlg;
}

const files = new WeakMap<HTMLDialogElement, FileList>();
/** The open files of that list; none until Neovim says so (an older one never does). */
const openFiles = new WeakMap<HTMLDialogElement, OpenFile[]>();

/** Write what Neovim said into the two buttons, which stay: one may have the focus. */
function syncPlaces(dlg: HTMLDialogElement, places: FilePlaces | undefined): void {
  dlg.querySelector<HTMLElement>('.mdview-filepicker-places')!.hidden = !places;
  if (!places) return;
  const set = (place: 'cwd' | 'doc', folder: string, listed: boolean, off: boolean) => {
    const button = dlg.querySelector<HTMLButtonElement>(`button[data-place="${place}"]`)!;
    button.querySelector('.mdview-filepicker-place-folder')!.textContent = folder;
    button.setAttribute('aria-pressed', String(listed));
    // Not `disabled`: the reason stays within reach of the keyboard.
    if (off) button.setAttribute('aria-disabled', 'true');
    else button.removeAttribute('aria-disabled');
  };
  set('cwd', places.cwd, places.cwdListed, false);
  const doc = places.same ? 'the same folder' : (places.doc ?? places.why);
  set('doc', doc, places.docListed, places.doc === null);
}

/** After a pick with the dialog kept open: mark the row and say what happened. */
function markOpened(button: Element, where: OpenWhere | undefined, background: boolean): void {
  const row = button.closest('li');
  const dlg = button.closest('dialog');
  if (!row || !dlg) return;
  row.classList.add('mdview-filepicker-opened');
  const path = button.getAttribute('data-path') ?? '';
  const place = where === 'tab' || where === 'split' ? where : 'buffer';
  let how = 'listed as a buffer in the background';
  if (!background || place !== 'buffer') {
    const { title } = OPEN_WHERE.find(w => w.id === place)!;
    how = title.replace(/^Open /, 'opened ') + (background ? ', in the background' : '');
  }
  dlg.querySelector<HTMLElement>('.mdview-filepicker-status')!.textContent = `${path}: ${how}`;
}

/** The color strip and the group's name on the row of an open file; none for any other. */
function markGroup(row: HTMLElement, file: HTMLElement, group: BufGroup | undefined): void {
  const base = file.dataset.baseTitle ?? file.title;
  if (!group) {
    delete row.dataset.groupColor;
    if (file.dataset.baseTitle !== undefined) {
      file.title = base;
      delete file.dataset.baseTitle;
      file.querySelector('.mdview-filepicker-group')?.remove();
    }
    return;
  }
  file.dataset.baseTitle = base;
  row.dataset.groupColor = String(group.color);
  file.title = `${base} (${groupText(group)})`;
  let name = file.querySelector<HTMLElement>('.mdview-filepicker-group');
  if (!name) {
    name = file.ownerDocument.createElement('span');
    name.className = 'mdview-sr-only mdview-filepicker-group';
    file.append(name);
  }
  name.textContent = `, ${groupText(group)}`;
}

/** Give the rows the × of their open buffers, touching only those that changed. */
function syncClose(dlg: HTMLDialogElement): void {
  const doc = dlg.ownerDocument;
  const open = new Map(openFiles.get(dlg)?.map(f => [f.path, f]));
  for (const places of Array.from(dlg.querySelectorAll<HTMLElement>('.mdview-filepicker-where'))) {
    const row = places.closest('li')!;
    const file = row.querySelector<HTMLButtonElement>('.mdview-filepicker-file')!;
    const before = places.querySelector('button.mdview-tab-close');
    const entry = open.get(file.dataset.path!);
    markGroup(row, file, entry?.group);
    if (!entry) {
      if (!before) continue;
      // Keyboard users stay in the row.
      if (before === doc.activeElement) file.focus({ preventScroll: true });
      before.remove();
      row.classList.remove('mdview-filepicker-opened');
      continue;
    }
    const next = closeButton(doc, { ...entry, name: entry.path });
    if (before?.getAttribute('data-href') === next.dataset.href) continue;
    const focused = before !== null && before === doc.activeElement;
    before?.remove();
    places.prepend(next);
    if (focused) next.focus({ preventScroll: true });
  }
}

function render(dlg: HTMLDialogElement): void {
  const doc = dlg.ownerDocument;
  const data = files.get(dlg);
  if (!data) return;
  const search = dlg.querySelector<HTMLInputElement>('input[type="search"]')!;
  const list = dlg.querySelector<HTMLUListElement>('.mdview-filepicker-list')!;
  const status = dlg.querySelector<HTMLElement>('.mdview-filepicker-status')!;
  const hits = match(data.list, search.value);
  const shown = hits.slice(0, MAX_SHOWN);
  list.replaceChildren(
    ...shown.map(path => {
      const li = doc.createElement('li');
      const button = doc.createElement('button');
      button.type = 'button';
      button.className = 'mdview-filepicker-file';
      button.dataset.path = path;
      button.textContent = path;
      button.title = `Open in the current window (${MODIFIERS})`;
      const places = doc.createElement('span');
      places.className = 'mdview-filepicker-where';
      for (const w of OPEN_WHERE) {
        const b = doc.createElement('button');
        b.type = 'button';
        b.dataset.path = path;
        b.dataset.where = w.id;
        b.textContent = w.label;
        b.title = `${w.title} (${MODIFIERS})`;
        b.setAttribute('aria-label', `${w.title}: ${path}`);
        places.append(b);
      }
      li.append(button, places);
      return li;
    }),
  );
  syncClose(dlg);
  let text =
    hits.length === 0
      ? 'No file matches.'
      : `${hits.length} file${hits.length === 1 ? '' : 's'}` +
        (hits.length > shown.length ? `, the first ${shown.length} shown: narrow the search` : '');
  if (data.truncated) text += ' (the folder is large: not every file is listed)';
  status.textContent = text;
}

/**
 * Show `data` in the dialog (opening it if it is closed). `onPick` gets the
 * href of the chosen file.
 */
export function showFiles(
  data: FileList,
  onPick: (href: string) => void,
  doc: Document = document,
): void {
  const dlg = dialog(doc, onPick);
  const before = files.get(dlg);
  files.set(dlg, data);
  // Neovim says again which are open, right after a list.
  openFiles.delete(dlg);
  dlg.querySelector<HTMLElement>('.mdview-filepicker-cwd')!.textContent = data.cwd;
  syncPlaces(dlg, data.places);
  const search = dlg.querySelector<HTMLInputElement>('input[type="search"]')!;
  const folder = dlg.querySelector<HTMLInputElement>(`#${DIALOG_ID}-folder`)!;
  if (!dlg.open) {
    search.value = '';
    folder.value = data.cwd;
    dlg.showModal();
  } else if (before?.cwd !== data.cwd) {
    // Another folder: its own names, so the old search would hide them.
    search.value = '';
    folder.value = data.cwd;
    // On one of the two buttons the focus stays, to go back and forth.
    if (!doc.activeElement?.matches('button[data-place]')) search.focus();
  }
  render(dlg);
}

/** The open files changed: update the × of the rows, if the list shown is the one meant. */
export function updateOpenFiles(update: OpenFiles, doc: Document = document): void {
  const dlg = doc.getElementById(DIALOG_ID);
  if (!(dlg instanceof HTMLDialogElement)) return;
  if (files.get(dlg)?.cwd !== update.cwd) return;
  openFiles.set(dlg, update.open);
  syncClose(dlg);
}

/** The two buttons stand for other folders now; the list shown stays. */
export function updatePlaces(places: FilePlaces, doc: Document = document): void {
  const dlg = doc.getElementById(DIALOG_ID);
  if (dlg instanceof HTMLDialogElement) syncPlaces(dlg, places);
}

/**
 * Say `message` in the status line of the dialog while it is open: the page
 * under it is inert, so its toast is dimmed and not announced.
 */
export function noteInDialog(message: string, doc: Document = document): void {
  const dlg = doc.getElementById(DIALOG_ID);
  if (!(dlg instanceof HTMLDialogElement) || !dlg.open) return;
  dlg.querySelector<HTMLElement>('.mdview-filepicker-status')!.textContent = message;
}
