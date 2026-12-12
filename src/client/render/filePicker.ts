// src/client/render/filePicker.ts
//
// "Open…" in the buffer and group bars: the files under Neovim's working
// directory, in a modal <dialog> with a search field. The button asks Neovim
// for the list ("mdview-tab:files"); Neovim answers with the `files` field of a
// control message; a pick sends "mdview-tab:open:<path>" (path relative to the
// cwd, percent-encoded). Neovim opens only what it offered, so the page never
// names an arbitrary file.
//
// A native modal dialog: the browser makes the page inert, keeps the focus in
// it, closes it on Esc and gives the focus back to "Open…". `closedby="any"`
// adds a click on the backdrop, with a fallback where it is missing.

import { TAB_HREF_PREFIX } from './tabBar';

export { FILES_HREF } from './tabBar';
export const OPEN_HREF_PREFIX = `${TAB_HREF_PREFIX}open:`;
export const MAX_FILES = 2000;
export const MAX_PATH = 1000;
/** At most this many matches are shown; the search narrows the rest. */
export const MAX_SHOWN = 200;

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

/** The href a pick of `path` sends to /nav. */
export function openHref(path: string): string {
  return OPEN_HREF_PREFIX + encodeURIComponent(path);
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
  const close = doc.createElement('button');
  close.type = 'submit';
  close.value = '';
  close.textContent = 'Close';
  form.append(close);

  dlg.append(title, where, label, search, status, list, form);

  list.addEventListener('click', event => {
    const button = (event.target as Element | null)?.closest?.('button[data-path]');
    if (!button || !list.contains(button)) return;
    dlg.close();
    onPick(openHref(button.getAttribute('data-path') ?? ''));
  });
  search.addEventListener('input', () => render(dlg));
  // Enter in the search field opens the first match.
  search.addEventListener('keydown', event => {
    if (event.key !== 'Enter') return;
    event.preventDefault();
    list.querySelector<HTMLButtonElement>('button[data-path]')?.click();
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
      button.dataset.path = path;
      button.textContent = path;
      li.append(button);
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
  files.set(dlg, data);
  dlg.querySelector<HTMLElement>('.mdview-filepicker-cwd')!.textContent = data.cwd;
  if (!dlg.open) {
    dlg.querySelector<HTMLInputElement>('input[type="search"]')!.value = '';
    dlg.showModal();
  }
  render(dlg);
}
