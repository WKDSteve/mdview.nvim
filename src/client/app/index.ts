// src/client/app/index.ts
//
// What only the local app shows: the start page and the dialog that chooses a
// file or a folder on this computer (a browser hands a page no path, so the
// relay lists the folders). Loaded only in a tab of the app.

import './app.css';
import { button, el, icon } from '../frame/dom';
import { match } from '../render/filePicker';
import {
  browseHref,
  joinPath,
  openFolderHref,
  openPathHref,
  splitPath,
  type AppState,
  type Browse,
} from '../render/appState';

/** At most this many entries of a folder are shown; the search narrows the rest. */
const MAX_SHOWN = 300;
/** Files of an open folder named on the start page; the side bar has them all. */
const MAX_ON_START = 12;

export type Choose = 'file' | 'folder';

export interface AppView {
  /** Draw the start page into the document's place. */
  start(state: AppState): void;
  /** Ask for the dialog. */
  choose(what: Choose): void;
  /** The answer: show this folder in it. */
  browse(folder: Browse): void;
}

export function createApp(container: HTMLElement, send: (href: string) => void): AppView {
  let what: Choose = 'file';
  let shown: Browse | null = null;

  const choose = (next: Choose): void => {
    what = next;
    send(browseHref());
  };

  // ---- the start page ---------------------------------------------------------

  const entry = (path: string, folder: boolean, name?: string): HTMLElement => {
    const parts = splitPath(path);
    const node = button({
      icon: folder ? 'files' : 'document',
      class: 'mda-entry',
      title: path,
      onClick: () => send(folder ? openFolderHref(path) : openPathHref(path)),
    });
    node.append(
      el(
        'span',
        {},
        el('b', {}, name ?? parts.name),
        name === undefined && el('small', {}, folder ? `Folder in ${parts.folder}` : parts.folder),
      ),
    );
    return el('li', {}, node);
  };

  function start(state: AppState): void {
    const focused = container.contains(document.activeElement)
      ? (document.activeElement as HTMLElement).title
      : '';
    const folders = state.folders.flatMap(folder => [
      el('h2', {}, splitPath(folder.path).name),
      folder.files.length > 0
        ? el(
            'ul',
            {},
            ...folder.files
              .slice(0, MAX_ON_START)
              .map(file => entry(joinPath(folder.path, file), false, file)),
          )
        : el('p', {}, 'No Markdown or text files in it.'),
      folder.files.length > MAX_ON_START &&
        el('p', {}, `${folder.files.length - MAX_ON_START} more under Files, in the side bar.`),
    ]);
    container.replaceChildren(
      el(
        'div',
        { id: 'mda-start' },
        el('h1', {}, 'Read and write Markdown'),
        el(
          'div',
          { class: 'mda-open' },
          button({ icon: 'document', text: 'Open a file', onClick: () => choose('file') }),
          button({ icon: 'files', text: 'Open a folder', onClick: () => choose('folder') }),
        ),
        ...folders,
        el('h2', {}, 'Recent'),
        state.recent.length > 0
          ? el('ul', {}, ...state.recent.map(item => entry(item.path, item.folder)))
          : el('p', {}, 'What you open is listed here the next time.'),
      ),
    );
    if (focused) {
      Array.from(container.querySelectorAll('button'))
        .find(node => node.title === focused)
        ?.focus({ preventScroll: true });
    }
  }

  // ---- the dialog ---------------------------------------------------------------

  const title = el('h1', { id: 'mda-title' });
  const path = el('input', {
    type: 'text',
    id: 'mda-path',
    autocomplete: 'off',
    spellcheck: 'false',
    enterkeyhint: 'go',
  });
  const go = el(
    'form',
    { class: 'mda-path' },
    el('label', { for: 'mda-path' }, 'Folder'),
    path,
    el('button', { type: 'submit' }, 'Go'),
  );
  go.addEventListener('submit', ev => {
    ev.preventDefault();
    const dir = path.value.trim();
    if (dir) send(browseHref(dir));
  });
  const search = el('input', { type: 'search', id: 'mda-search', autocomplete: 'off' });
  search.addEventListener('input', () => draw());
  const status = el('p', { role: 'status' });
  const list = el('ul', { class: 'mda-list' });
  const close = (): void => dialog.close();
  const openFolder = button({
    text: 'Open this folder',
    class: 'mda-primary',
    onClick: () => {
      if (!shown) return;
      send(openFolderHref(shown.dir));
      close();
    },
  });
  const dialog = el(
    'dialog',
    { id: 'mda-dialog', closedby: 'any', 'aria-labelledby': 'mda-title' },
    title,
    go,
    el('div', { class: 'mda-path' }, el('label', { for: 'mda-search' }, 'Search'), search),
    status,
    list,
    el(
      'div',
      { class: 'mda-buttons' },
      openFolder,
      button({ text: 'Cancel', class: 'mda-plain', onClick: close }),
    ),
  );
  search.addEventListener('keydown', ev => {
    if (ev.key !== 'Enter' || ev.isComposing) return;
    ev.preventDefault();
    if (search.value.trim()) list.querySelector('button')?.click();
  });
  dialog.addEventListener('close', () => {
    what = 'file';
    dialog.remove();
  });

  function draw(): void {
    if (!shown) return;
    const { dir, parent, truncated } = shown;
    const query = search.value.trim();
    const row = (name: string, folder: boolean, onClick: () => void): HTMLElement =>
      el(
        'li',
        {},
        button({ icon: folder ? 'files' : 'document', text: name, class: 'mda-row', onClick }),
      );
    const dirs = match(shown.dirs, query);
    const files = what === 'file' ? match(shown.files, query) : [];
    const rows = [
      ...dirs.map(name => row(name, true, () => send(browseHref(joinPath(dir, name))))),
      ...files.map(name =>
        row(name, false, () => {
          send(openPathHref(joinPath(dir, name)));
          close();
        }),
      ),
    ];
    const up =
      parent !== null && !query
        ? [
            el(
              'li',
              {},
              button({
                icon: 'files',
                text: 'One folder up',
                class: 'mda-row',
                onClick: () => send(browseHref(parent)),
              }),
            ),
          ]
        : [];
    list.replaceChildren(...up, ...rows.slice(0, MAX_SHOWN));
    const count = (n: number, one: string): string => `${n} ${one}${n === 1 ? '' : 's'}`;
    status.textContent =
      (what === 'file'
        ? `${count(dirs.length, 'folder')}, ${count(files.length, 'Markdown or text file')}`
        : count(dirs.length, 'folder')) +
      (truncated || rows.length > MAX_SHOWN
        ? ' (not all are shown: search, or type the path)'
        : '');
  }

  return {
    start,
    choose,
    browse(folder) {
      shown = folder;
      title.textContent = what === 'file' ? 'Open a file' : 'Open a folder';
      path.value = folder.dir;
      search.value = '';
      openFolder.replaceChildren(icon('files'), el('span', {}, 'Open this folder'));
      draw();
      list.scrollTop = 0;
      if (!dialog.open) {
        document.body.append(dialog);
        dialog.showModal();
      }
      search.focus();
    },
  };
}
