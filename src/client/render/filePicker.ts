// src/client/render/filePicker.ts
//
// The file explorer ("Open…" of the buffer bar, the explorer and case icons of
// the group bar): the files under a folder, in a modal <dialog> with a search
// field. The button asks Neovim for the list ("mdview-tab:files" for its cwd,
// "mdview-tab:files:case" for browser.case_dir); Neovim answers with the
// `files` field of a control message. The folder field above the list asks
// for another folder ("mdview-tab:files:dir:<dir>", percent-encoded; Neovim
// expands `~` and takes a relative one from the folder shown). A pick sends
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
// A native modal dialog: the browser makes the page inert, keeps the focus in
// it, closes it on Esc and gives the focus back to "Open…". `closedby="any"`
// adds a click on the backdrop, with a fallback where it is missing.

import { TAB_HREF_PREFIX } from './tabBar';

export { FILES_HREF } from './tabBar';
export const OPEN_HREF_PREFIX = `${TAB_HREF_PREFIX}open:`;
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

export interface FileList {
  /** The cwd as Neovim shows it (`~/notes`): only a label. */
  cwd: string;
  /** Relative, `/`-separated paths. */
  list: string[];
  /** Neovim stopped before the end (a very large directory). */
  truncated: boolean;
}

/** The `files` field of a control message, or undefined when it is not one. */
export function parseFiles(raw: unknown): FileList | undefined {
  if (typeof raw !== 'object' || raw === null) return undefined;
  const { cwd, list, truncated } = raw as Record<string, unknown>;
  if (typeof cwd !== 'string' || !Array.isArray(list)) return undefined;
  const paths: string[] = [];
  for (const p of list) {
    if (paths.length >= MAX_FILES) break;
    if (typeof p === 'string' && p !== '' && p.length <= MAX_PATH) paths.push(p);
  }
  return { cwd: cwd.slice(0, MAX_PATH), list: paths, truncated: truncated === true };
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

  dlg.append(title, where, folder, label, search, status, list, form);

  // Opens `button`'s file where it says, the way the modifiers of `event` say.
  const pick = (button: Element, event: MouseEvent | KeyboardEvent): void => {
    const where = OPEN_WHERE.find(w => w.id === button.getAttribute('data-where'))?.id;
    const background = event.shiftKey;
    const keep = background || event.ctrlKey || event.metaKey;
    if (!keep) dlg.close();
    onPick(openHref(button.getAttribute('data-path') ?? '', where, background));
    if (keep) markOpened(button, where, background);
  };
  list.addEventListener('click', event => {
    const button = (event.target as Element | null)?.closest?.('button[data-path]');
    if (!button || !list.contains(button)) return;
    pick(button, event);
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
  dlg.querySelector<HTMLElement>('.mdview-filepicker-cwd')!.textContent = data.cwd;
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
    search.focus();
  }
  render(dlg);
}
