// @vitest-environment jsdom
// tests/client/filePicker.dom.test.ts
//
// "Open…" of the buffer and group bars and the file dialog it opens
// (render/filePicker.ts): what it accepts from Neovim, how the search narrows
// the list, and what a pick sends back.

import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import {
  FILES_HREF,
  MAX_SHOWN,
  match,
  openHref,
  parseFiles,
  showFiles,
} from '../../src/client/render/filePicker';
import { applyBuffers, applyGroups } from '../../src/client/render/tabBar';
import { parseControl } from '../../src/client/render/controlMessage';

beforeAll(() => {
  // jsdom has <dialog> but not its methods (no top layer): open and close
  // through the `open` attribute are enough here.
  const proto = HTMLDialogElement.prototype;
  if (typeof proto.showModal !== 'function') {
    proto.showModal = function (this: HTMLDialogElement) {
      this.setAttribute('open', '');
    };
  }
  if (typeof proto.close !== 'function') {
    proto.close = function (this: HTMLDialogElement) {
      this.removeAttribute('open');
    };
  }
});

afterEach(() => {
  document.body.replaceChildren();
});

const LIST = ['README.md', 'docs/guide.md', 'docs/notes/todo.md', 'src/main.lua', 'Readme-old.txt'];

function dialog(): HTMLDialogElement {
  return document.getElementById('mdview-filepicker') as HTMLDialogElement;
}
function shown(): string[] {
  return [...dialog().querySelectorAll<HTMLButtonElement>('button[data-path]')].map(
    b => b.dataset.path!,
  );
}
function search(text: string): void {
  const input = dialog().querySelector<HTMLInputElement>('input[type="search"]')!;
  input.value = text;
  input.dispatchEvent(new Event('input'));
}

describe('the files Neovim sends', () => {
  it('keep the paths that are strings, drop the rest, and need a cwd and a list', () => {
    expect(
      parseFiles({ cwd: '~/n', list: ['a.md', 3, '', null, 'b/c.md'], truncated: true }),
    ).toEqual({
      cwd: '~/n',
      list: ['a.md', 'b/c.md'],
      truncated: true,
    });
    expect(parseFiles({ cwd: '~/n' })).toBeUndefined();
    expect(parseFiles({ list: [] })).toBeUndefined();
    expect(parseFiles('x')).toBeUndefined();
  });

  it('come through the control message', () => {
    expect(parseControl(JSON.stringify({ files: { cwd: '~', list: ['a.md'] } })).files).toEqual({
      cwd: '~',
      list: ['a.md'],
      truncated: false,
    });
  });
});

describe('the search', () => {
  it('keeps the paths with every word, file names starting with the first word first', () => {
    expect(match(LIST, '')).toEqual(LIST);
    expect(match(LIST, 'readme')).toEqual(['README.md', 'Readme-old.txt']);
    expect(match(LIST, 'docs md')).toEqual(['docs/guide.md', 'docs/notes/todo.md']);
    expect(match(LIST, 'todo')).toEqual(['docs/notes/todo.md']);
    expect(match(['a/todo-list.md', 'todo.md'], 'todo')).toEqual(['a/todo-list.md', 'todo.md']);
    expect(match(['x/guide-todo.md', 'todo.md'], 'todo')).toEqual(['todo.md', 'x/guide-todo.md']);
  });
});

describe('"Open…" in the bars', () => {
  it('is the last entry of the buffer bar and of the group bar, and asks for the files', () => {
    const picks: string[] = [];
    applyBuffers([{ id: 1, name: 'a.md', md: true, modified: false, current: true }], h =>
      picks.push(h),
    );
    applyGroups(
      [
        {
          id: 1,
          nr: 1,
          current: true,
          buffers: [{ id: 1, name: 'a.md', md: true, modified: false, current: true }],
        },
      ],
      h => picks.push(h),
    );
    for (const id of ['mdview-bufferbar', 'mdview-groupbar']) {
      const last = document.getElementById(id)!.lastElementChild as HTMLButtonElement;
      expect(last.textContent).toBe('Open…');
      expect(last.getAttribute('aria-haspopup')).toBe('dialog');
      last.click();
    }
    expect(picks).toEqual([FILES_HREF, FILES_HREF]);
  });
});

describe('the dialog', () => {
  it('opens named by its heading, with the cwd and every file', () => {
    showFiles({ cwd: '~/notes', list: LIST, truncated: false }, () => {});
    const dlg = dialog();
    expect(dlg.open).toBe(true);
    expect(dlg.getAttribute('closedby')).toBe('any');
    expect(document.getElementById(dlg.getAttribute('aria-labelledby')!)!.textContent).toBe(
      'Open a file',
    );
    expect(dlg.querySelector('.mdview-filepicker-cwd')!.textContent).toBe('~/notes');
    expect(shown()).toEqual(LIST);
    expect(dlg.querySelector('[role="status"]')!.textContent).toBe('5 files');
  });

  it('narrows the list as one types, and says when nothing matches', () => {
    showFiles({ cwd: '~', list: LIST, truncated: false }, () => {});
    search('docs');
    expect(shown()).toEqual(['docs/guide.md', 'docs/notes/todo.md']);
    search('nothing-like-it');
    expect(shown()).toEqual([]);
    expect(dialog().querySelector('[role="status"]')!.textContent).toBe('No file matches.');
  });

  it('sends the picked path, encoded, and closes', () => {
    const onPick = vi.fn();
    showFiles({ cwd: '~', list: ['a b/ü&x.md'], truncated: false }, onPick);
    dialog().querySelector<HTMLButtonElement>('button[data-path]')!.click();
    expect(onPick).toHaveBeenCalledWith(openHref('a b/ü&x.md'));
    expect(openHref('a b/ü&x.md')).toBe('mdview-tab:open:a%20b%2F%C3%BC%26x.md');
    expect(dialog().open).toBe(false);
  });

  it('opens the first match on Enter in the search field', () => {
    const onPick = vi.fn();
    showFiles({ cwd: '~', list: LIST, truncated: false }, onPick);
    search('todo');
    const input = dialog().querySelector<HTMLInputElement>('input[type="search"]')!;
    input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
    expect(onPick).toHaveBeenCalledWith(openHref('docs/notes/todo.md'));
  });

  it('shows at most MAX_SHOWN and says so, and says when Neovim cut the list', () => {
    const many = Array.from({ length: MAX_SHOWN + 5 }, (_, i) => `f${i}.md`);
    showFiles({ cwd: '~', list: many, truncated: true }, () => {});
    expect(shown()).toHaveLength(MAX_SHOWN);
    const status = dialog().querySelector('[role="status"]')!.textContent!;
    expect(status).toContain(`${MAX_SHOWN + 5} files, the first ${MAX_SHOWN} shown`);
    expect(status).toContain('not every file is listed');
  });

  it('shows paths as text, never as markup', () => {
    showFiles(
      { cwd: '<b>x</b>', list: ['<img src=x onerror=alert(1)>.md'], truncated: false },
      () => {},
    );
    expect(dialog().querySelector('img')).toBeNull();
    expect(dialog().querySelector('b')).toBeNull();
  });
});
