// @vitest-environment jsdom
// TESTS/client/app.dom.test.ts
// The local app (no Neovim): what the relay says of it, its start page, its dialog, its files in the side bar.

import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { createApp } from '../../src/client/app';
import { createFrame } from '../../src/client/frame';
import {
  browseHref,
  copiedPath,
  helloHref,
  joinPath,
  newTabQuery,
  parseApp,
  parseBrowse,
  splitPath,
  type AppState,
} from '../../src/client/render/appState';
import { parseControl } from '../../src/client/render/controlMessage';
import { parseGroups } from '../../src/client/render/tabBar';

const state: AppState = {
  start: true,
  recent: [
    { path: '/n/<b>a.md', folder: false },
    { path: '/n/docs', folder: true },
  ],
  folders: [
    {
      path: '/n/docs',
      files: Array.from({ length: 14 }, (_, i) => `part/f${i}.md`),
      truncated: false,
    },
  ],
  docs: [
    { id: 3, path: '/n/docs/part/f3.md' },
    { id: 4, path: '/other/x.md' },
  ],
};

let sent: string[];
const send = (href: string): void => void sent.push(href);
const click = (root: ParentNode, text: string): void => {
  const node = Array.from(root.querySelectorAll('button')).find(b => b.textContent === text);
  expect(node, text).toBeDefined();
  node!.click();
};

beforeEach(() => {
  sent = [];
  document.body.innerHTML = '<div id="mdview-root"></div>';
  window.matchMedia = vi.fn().mockReturnValue({
    matches: false,
    addEventListener: () => undefined,
    removeEventListener: () => undefined,
  }) as unknown as typeof window.matchMedia;
  HTMLDialogElement.prototype.showModal = function () {
    this.open = true;
  };
  HTMLDialogElement.prototype.close = function () {
    this.open = false;
    this.dispatchEvent(new Event('close'));
  };
});
afterEach(() => vi.useRealTimers());

describe('what the relay says', () => {
  it('takes what is well formed', () => {
    expect(parseApp({ start: 'yes' })).toBeUndefined();
    expect(parseApp({ start: false, recent: [1, { path: 2 }], folders: [{}], docs: null })).toEqual(
      {
        start: false,
        recent: [],
        folders: [],
        docs: [],
      },
    );
    expect(parseBrowse({ dir: '/', parent: '', dirs: ['a', 1], files: 'x' })).toEqual({
      dir: '/',
      parent: null,
      dirs: ['a'],
      files: [],
      truncated: false,
    });
    expect(parseControl(JSON.stringify({ app: state }))?.app).toEqual(state);
  });

  it('reads paths of both kinds', () => {
    expect(joinPath('/n', 'a/b.md')).toBe('/n/a/b.md');
    expect(joinPath('/', 'a')).toBe('/a');
    expect(joinPath('C:\\n', 'a/b.md')).toBe('C:\\n\\a\\b.md');
    expect(splitPath('C:\\n\\a.md')).toEqual({ folder: 'C:\\n', name: 'a.md' });
    expect(splitPath('/a.md')).toEqual({ folder: '/', name: 'a.md' });
  });

  it('copies paths itself', () => {
    expect(copiedPath('mdview-tab:do:copy-abs:3:1', state)).toBe('/n/docs/part/f3.md');
    expect(copiedPath('mdview-tab:do:copy-rel:3:1', state)).toBe('part/f3.md');
    expect(copiedPath('mdview-tab:do:copy-rel:4:1', state)).toBe('/other/x.md');
    expect(copiedPath('mdview-tab:do:copy-name:3:1', state)).toBe('f3.md');
    expect(copiedPath('mdview-tab:close:3', state)).toBeNull();
  });

  it('gives a linked document a view of its own', () => {
    const next = new URLSearchParams(
      newTabQuery(new URLSearchParams('app=1&key=app:one&token=t&theme=plain'), 'a b.md'),
    );
    expect(next.get('key')).toMatch(/^app:[0-9a-f-]{36}$/);
    expect(['token', 'theme', 'from', 'link'].map(n => next.get(n))).toEqual([
      't',
      'plain',
      'app:one',
      'a b.md',
    ]);
    expect(helloHref('app:one', 'a:b.md')).toBe('mdview-app:hello:app%3Aone:a%3Ab.md');
    expect(helloHref(null, null)).toBe('mdview-app:hello');
  });
});

describe('the start page and the dialog', () => {
  const root = (): HTMLElement => document.getElementById('mdview-root')!;

  it('opens what is clicked, and shows names as text', () => {
    createApp(root(), send).start(state);
    expect(root().querySelector('b > b')).toBeNull();
    expect(root().querySelectorAll('ul')[0].children).toHaveLength(12);
    expect(root().textContent).toContain('2 more under Files');
    click(root(), 'part/f0.md');
    click(root(), '<b>a.md/n');
    click(root(), 'docsFolder in /n');
    click(root(), 'Open a folder');
    expect(sent).toEqual([
      'mdview-app:open:%2Fn%2Fdocs%2Fpart%2Ff0.md',
      'mdview-app:open:%2Fn%2F%3Cb%3Ea.md',
      'mdview-app:folder:%2Fn%2Fdocs',
      browseHref(),
    ]);
  });

  it('walks through the folders', () => {
    const app = createApp(root(), send);
    const folder = { dir: '/n', parent: '/', dirs: ['docs'], files: ['a.md'], truncated: false };
    app.choose('folder');
    app.browse(folder);
    const dialog = document.querySelector<HTMLDialogElement>('#mda-dialog')!;
    expect(dialog.textContent).toContain('Open a folder');
    expect(dialog.textContent).not.toContain('a.md');
    click(dialog, 'docs');
    click(dialog, 'One folder up');
    click(dialog, 'Open this folder');
    expect(sent.slice(1)).toEqual([
      browseHref('/n/docs'),
      browseHref('/'),
      'mdview-app:folder:%2Fn',
    ]);
    expect(document.querySelector('#mda-dialog')).toBeNull();

    // The next one (the icon in the bar) is for a file again.
    app.browse(folder);
    click(document, 'a.md');
    expect(sent.at(-1)).toBe('mdview-app:open:%2Fn%2Fa.md');
    expect(document.querySelector('#mda-dialog')).toBeNull();
  });
});

describe('the frame without Neovim', () => {
  it('has the files of the folders, and nothing that needs Neovim', () => {
    const choose = vi.fn();
    const frame = createFrame({
      container: document.getElementById('mdview-root')!,
      send,
      text: () => '',
      document: () => '',
      app: { choose },
    });
    frame.show();
    frame.groups(
      parseGroups([
        {
          id: 1,
          nr: 1,
          current: true,
          buffers: [{ id: 3, name: 'f3.md', md: true, current: true }],
        },
      ])!,
    );
    frame.app(state);
    const side = document.getElementById('mdf-side')!;
    expect(side.querySelector('h2')?.textContent).toBe('Files');
    expect(document.body.textContent).not.toMatch(/Neovim|Present|Language|Hide all/);
    expect(side.querySelectorAll('[aria-current]')).toHaveLength(2);
    const search = side.querySelector<HTMLInputElement>('.mdf-file-search')!;
    search.value = 'f13';
    search.dispatchEvent(new Event('input'));
    expect(side.querySelectorAll('ul')[1].children).toHaveLength(1);
    click(side, 'part/f13.md');
    side.querySelector<HTMLElement>('[aria-label="Close the folder docs"]')!.click();
    expect(sent.slice(-2)).toEqual([
      'mdview-app:open:%2Fn%2Fdocs%2Fpart%2Ff13.md',
      'mdview-app:close-folder:%2Fn%2Fdocs',
    ]);
    click(side, 'Open a folder');
    expect(choose).toHaveBeenCalledWith('folder');
    frame.hide();
  });
});
