// @vitest-environment jsdom
// tests/client/filePicker.dom.test.ts
//
// "Open…" of the buffer bar, the explorer and case icons of the group bar and
// the file dialog they open (render/filePicker.ts): what it accepts from
// Neovim, how the search narrows the list, what the folder field asks for and
// what a pick sends back.

import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import {
  DOC_FILES_HREF,
  FILES_HREF,
  MAX_SHOWN,
  dirHref,
  match,
  noteInDialog,
  openHref,
  parseFiles,
  parseOpenFiles,
  parsePlaces,
  showFiles,
  updateOpenFiles,
  updatePlaces,
  type FilePlaces,
} from '../../src/client/render/filePicker';
import {
  CASE_FILES_HREF,
  applyBuffers,
  applyGroups,
  closeHref,
  discardHref,
} from '../../src/client/render/tabBar';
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
  return [...dialog().querySelectorAll<HTMLButtonElement>('button.mdview-filepicker-file')].map(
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

const GROUP = [
  {
    id: 1,
    nr: 1,
    current: true,
    buffers: [{ id: 1, name: 'a.md', md: true, modified: false, current: true }],
  },
];

describe('"Open…" in the buffer bar', () => {
  it('is its last entry, and asks for the files', () => {
    const picks: string[] = [];
    applyBuffers([{ id: 1, name: 'a.md', md: true, modified: false, current: true }], h =>
      picks.push(h),
    );
    const last = document.getElementById('mdview-bufferbar')!.lastElementChild as HTMLButtonElement;
    expect(last.textContent).toBe('Open…');
    expect(last.getAttribute('aria-haspopup')).toBe('dialog');
    last.click();
    expect(picks).toEqual([FILES_HREF]);
  });
});

describe('the icons of the group bar', () => {
  const icons = () => [
    ...document.querySelectorAll<HTMLButtonElement>(
      '#mdview-groupbar .mdview-bar-tools-stack button',
    ),
  ];

  it('start the bar with the file explorer, and no Open… at its end', () => {
    const picks: string[] = [];
    applyGroups(GROUP, h => picks.push(h));
    const bar = document.getElementById('mdview-groupbar')!;
    expect(bar.firstElementChild!.classList.contains('mdview-bar-tools')).toBe(true);
    expect(bar.querySelector('.mdview-tab-open')).toBeNull();
    expect(icons().map(b => b.getAttribute('aria-label'))).toEqual(['Open a file (file explorer)']);
    expect(icons()[0].getAttribute('aria-haspopup')).toBe('dialog');
    expect(icons()[0].querySelector('svg')!.getAttribute('aria-hidden')).toBe('true');
    icons()[0].click();
    expect(picks).toEqual([FILES_HREF]);
  });

  it('put the case icon above the explorer when Neovim names a case folder', () => {
    const picks: string[] = [];
    applyGroups(GROUP, h => picks.push(h), document, '~/Cases');
    expect(icons().map(b => b.dataset.href)).toEqual([CASE_FILES_HREF, FILES_HREF]);
    expect(icons()[0].getAttribute('aria-label')).toBe('Open a file from the case folder ~/Cases');
    icons()[0].click();
    expect(picks).toEqual([CASE_FILES_HREF]);
    // Without one (the next list says false) the case icon goes again.
    applyGroups(GROUP, () => {}, document, false);
    expect(icons().map(b => b.dataset.href)).toEqual([FILES_HREF]);
  });

  it('take caseDir from the control message', () => {
    expect(parseControl(JSON.stringify({ caseDir: '~/Cases' }))!.caseDir).toBe('~/Cases');
    expect(parseControl(JSON.stringify({ caseDir: false }))!.caseDir).toBe(false);
    expect(parseControl(JSON.stringify({ caseDir: '' }))!.caseDir).toBeUndefined();
    expect(parseControl(JSON.stringify({ caseDir: 3 }))!.caseDir).toBeUndefined();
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

  it('has a button per place at the right end of every row', () => {
    showFiles({ cwd: '~', list: LIST, truncated: false }, () => {});
    const row = dialog().querySelector('li')!;
    const names = [...row.querySelectorAll<HTMLButtonElement>('.mdview-filepicker-where button')];
    expect(names.map(b => b.dataset.where)).toEqual(['tab', 'split', 'buffer']);
    expect(
      names.every(b => b.dataset.path === row.querySelector<HTMLElement>('button')!.dataset.path),
    ).toBe(true);
  });

  it('sends the place of a button and closes the dialog', () => {
    const onPick = vi.fn();
    showFiles({ cwd: '~', list: LIST, truncated: false }, onPick);
    dialog().querySelector<HTMLButtonElement>('button[data-where="tab"]')!.click();
    const path = dialog().querySelector<HTMLElement>('button[data-where="tab"]')!.dataset.path!;
    expect(onPick).toHaveBeenCalledWith(openHref(path, 'tab'));
    expect(openHref('a b.md', 'buffer')).toBe('mdview-tab:open:a%20b.md:buffer');
    expect(dialog().open).toBe(false);
  });

  // The same rules for the row and each of its buttons.
  describe.each([
    ['the row', 'button.mdview-filepicker-file', undefined, 'buffer in the current window'],
    ['Tab', 'button[data-where="tab"]', 'tab', 'new tab'],
    ['Split', 'button[data-where="split"]', 'split', 'split of the current window'],
    ['Buffer', 'button[data-where="buffer"]', 'buffer', 'buffer in the current window'],
  ] as const)('a click on %s', (_, selector, where, place) => {
    const pick = (init: MouseEventInit) => {
      const onPick = vi.fn();
      showFiles({ cwd: '~', list: LIST, truncated: false }, onPick);
      const button = dialog().querySelector<HTMLButtonElement>(selector)!;
      button.dispatchEvent(new MouseEvent('click', { bubbles: true, ...init }));
      expect(onPick).toHaveBeenCalledTimes(1);
      return {
        href: onPick.mock.calls[0][0] as string,
        path: button.dataset.path!,
        marked: button.closest('li')!.classList.contains('mdview-filepicker-opened'),
        status: dialog().querySelector('.mdview-filepicker-status')!.textContent,
      };
    };

    it('opens the file there and closes the dialog', () => {
      const { href, path } = pick({});
      expect(href).toBe(openHref(path, where));
      expect(href).not.toMatch(/:bg$/);
      expect(dialog().open).toBe(false);
    });

    it('with Shift opens it in the background, and the dialog stays', () => {
      const { href, path, marked, status } = pick({ shiftKey: true });
      expect(href).toBe(openHref(path, where, true));
      expect(href).toMatch(/:bg$/);
      expect(dialog().open).toBe(true);
      expect(marked).toBe(true);
      expect(status).toContain(path);
      expect(status).toContain('in the background');
    });

    it.each([
      ['Ctrl', { ctrlKey: true }],
      ['Cmd', { metaKey: true }],
    ] as const)('with %s opens it as a plain click does, but the dialog stays', (_key, init) => {
      const { href, path, marked, status } = pick(init);
      expect(href).toBe(openHref(path, where));
      expect(dialog().open).toBe(true);
      expect(marked).toBe(true);
      expect(status).toMatch(new RegExp(`^${path}: opened (as a|in a) ${place}$`));
    });
  });

  it('says in the title of every button what the modifiers do', () => {
    showFiles({ cwd: '~', list: ['a.md'], truncated: false }, () => {});
    const titles = [...dialog().querySelectorAll<HTMLButtonElement>('li button')].map(b => b.title);
    expect(titles).toHaveLength(4);
    for (const t of titles) {
      expect(t).toMatch(/Shift: in the background, Ctrl\/Cmd: keep this list open/);
    }
  });

  it('builds the href from the path, the place and the background', () => {
    expect(openHref('a b.md')).toBe('mdview-tab:open:a%20b.md');
    expect(openHref('a b.md', undefined, true)).toBe('mdview-tab:open:a%20b.md:bg');
    expect(openHref('a:bg', 'tab', true)).toBe('mdview-tab:open:a%3Abg:tab:bg');
  });

  it.each([
    ['Enter', {}, false, false],
    ['Shift+Enter', { shiftKey: true }, true, true],
    ['Ctrl+Enter', { ctrlKey: true }, false, true],
    ['Cmd+Enter', { metaKey: true }, false, true],
  ] as const)('%s in the search field is that click on the first match', (_, init, bg, open) => {
    const onPick = vi.fn();
    showFiles({ cwd: '~', list: LIST, truncated: false }, onPick);
    search('todo');
    dialog()
      .querySelector<HTMLInputElement>('input[type="search"]')!
      .dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, ...init }));
    expect(onPick.mock.calls).toEqual([[openHref('docs/notes/todo.md', undefined, bg)]]);
    expect(dialog().open).toBe(open);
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

describe('the folder field', () => {
  const folder = () => dialog().querySelector<HTMLInputElement>('#mdview-filepicker-folder')!;

  it('shows the folder listed, and asks Neovim for the one typed in', () => {
    const onPick = vi.fn();
    showFiles({ cwd: '~/notes', list: LIST, truncated: false }, onPick);
    expect(folder().value).toBe('~/notes');
    expect(document.querySelector(`label[for="${folder().id}"]`)!.textContent).toBe('Folder');
    folder().value = ' ~/Cases/2026 a&b ';
    folder().form!.requestSubmit();
    expect(onPick).toHaveBeenCalledWith(dirHref('~/Cases/2026 a&b'));
    expect(dirHref('~/Cases/2026 a&b')).toBe('mdview-tab:files:dir:~%2FCases%2F2026%20a%26b');
    // The dialog stays open for the answer.
    expect(dialog().open).toBe(true);
  });

  it('sends nothing for an empty folder', () => {
    const onPick = vi.fn();
    showFiles({ cwd: '~', list: LIST, truncated: false }, onPick);
    folder().value = '  ';
    folder().form!.requestSubmit();
    expect(onPick).not.toHaveBeenCalled();
  });

  it('starts over with the new list: its folder, no search', () => {
    showFiles({ cwd: '~/notes', list: LIST, truncated: false }, () => {});
    search('docs');
    showFiles({ cwd: '~/Cases', list: ['x.md', 'y/z.md'], truncated: false }, () => {});
    expect(folder().value).toBe('~/Cases');
    expect(dialog().querySelector<HTMLInputElement>('input[type="search"]')!.value).toBe('');
    expect(shown()).toEqual(['x.md', 'y/z.md']);
    // The same folder again (a refresh) keeps what was typed.
    search('y');
    showFiles({ cwd: '~/Cases', list: ['x.md', 'y/z.md'], truncated: false }, () => {});
    expect(shown()).toEqual(['y/z.md']);
  });
});

describe('the × of a file that is open as a buffer', () => {
  const DATA = { cwd: '~', list: LIST, truncated: false };
  const row = (path: string) =>
    dialog().querySelector(`button.mdview-filepicker-file[data-path="${path}"]`)!.closest('li')!;
  const cross = (path: string) =>
    row(path).querySelector<HTMLButtonElement>('button.mdview-tab-close');
  const open = (...entries: [path: string, id: number, modified?: boolean][]) =>
    updateOpenFiles({
      cwd: '~',
      open: entries.map(([path, id, modified = false]) => ({ path, id, modified })),
    });

  it('comes through the control message; broken entries are dropped', () => {
    const list = [
      { path: 'a.md', id: 3, modified: true },
      { path: 'b.md', id: 4 },
      { path: 'c.md', id: 0 },
      { path: 'd.md', id: '5' },
      { id: 6 },
      null,
    ];
    expect(
      parseControl(JSON.stringify({ openFiles: { cwd: '~', open: list } }))!.openFiles,
    ).toEqual({
      cwd: '~',
      open: [
        { path: 'a.md', id: 3, modified: true },
        { path: 'b.md', id: 4, modified: false },
      ],
    });
    expect(parseOpenFiles({ cwd: '~' })).toBeUndefined();
    expect(parseOpenFiles({ open: [] })).toBeUndefined();
    expect(parseOpenFiles(null)).toBeUndefined();
  });

  it('is there before Tab, Split and Buffer in the rows of open files only, and names the file', () => {
    showFiles(DATA, () => {});
    expect(dialog().querySelector('.mdview-tab-close')).toBeNull();
    open(['docs/guide.md', 7]);
    const buttons = [
      ...row('docs/guide.md').querySelectorAll<HTMLButtonElement>(
        '.mdview-filepicker-where button',
      ),
    ];
    expect(buttons.map(b => b.textContent)).toEqual(['×', 'Tab', 'Split', 'Buffer']);
    expect(buttons[0].getAttribute('aria-label')).toBe('Close docs/guide.md');
    expect(dialog().querySelectorAll('.mdview-tab-close')).toHaveLength(1);
  });

  it('closes that buffer and leaves the dialog, its search and the row alone', () => {
    const onPick = vi.fn();
    showFiles(DATA, onPick);
    open(['docs/guide.md', 7]);
    search('docs');
    const kept = row('docs/guide.md');
    cross('docs/guide.md')!.click();
    expect(onPick.mock.calls).toEqual([[closeHref(7)]]);
    expect(dialog().open).toBe(true);
    // Neovim says it is closed.
    open();
    expect(cross('docs/guide.md')).toBeNull();
    expect(row('docs/guide.md')).toBe(kept);
    expect(shown()).toEqual(['docs/guide.md', 'docs/notes/todo.md']);
  });

  it('does not open the file again with the second click of a double click', () => {
    const onPick = vi.fn();
    showFiles(DATA, onPick);
    open(['README.md', 2]);
    const click = (on: Element, detail: number) =>
      on.dispatchEvent(new MouseEvent('click', { bubbles: true, detail }));
    const file = row('README.md').querySelector('button')!;
    click(cross('README.md')!, 1);
    open();
    click(file, 2);
    expect(onPick.mock.calls).toEqual([[closeHref(2)]]);
    expect(dialog().open).toBe(true);
    // A click of its own opens it.
    click(file, 1);
    expect(onPick).toHaveBeenLastCalledWith(openHref('README.md'));
  });

  it('asks before it discards unsaved changes', () => {
    const onPick = vi.fn();
    showFiles(DATA, onPick);
    open(['README.md', 2, true]);
    cross('README.md')!.click();
    expect(onPick).not.toHaveBeenCalled();
    expect(cross('README.md')!.textContent).toBe('Discard?');
    // An update about another file does not disarm it.
    open(['README.md', 2, true], ['src/main.lua', 9]);
    expect(cross('README.md')!.textContent).toBe('Discard?');
    cross('README.md')!.click();
    expect(onPick.mock.calls).toEqual([[discardHref(2)]]);
    expect(dialog().open).toBe(true);
  });

  it('follows the unsaved changes of the buffer, and keeps the focus', () => {
    showFiles(DATA, () => {});
    open(['README.md', 2]);
    cross('README.md')!.focus();
    open(['README.md', 2, true]);
    expect(cross('README.md')!.dataset.href).toBe(discardHref(2));
    expect(document.activeElement).toBe(cross('README.md'));
    // Closed: the × goes, the focus stays in the row.
    open();
    expect(document.activeElement).toBe(row('README.md').querySelector('button'));
  });

  it('takes the mark of an opened row away with the buffer', () => {
    showFiles(DATA, () => {});
    row('README.md')
      .querySelector('button')!
      .dispatchEvent(new MouseEvent('click', { bubbles: true, shiftKey: true }));
    // Not open yet: an update on the way does not take it away.
    open(['src/main.lua', 9]);
    expect(row('README.md').classList.contains('mdview-filepicker-opened')).toBe(true);
    open(['README.md', 2]);
    open();
    expect(row('README.md').classList.contains('mdview-filepicker-opened')).toBe(false);
  });

  it('stays through a search, and goes with a list of another folder', () => {
    showFiles(DATA, () => {});
    open(['README.md', 2]);
    search('docs');
    search('readme');
    expect(cross('README.md')).not.toBeNull();
    showFiles({ cwd: '~/other', list: ['README.md'], truncated: false }, () => {});
    expect(cross('README.md')).toBeNull();
    // A late word about the folder shown before is not about this list.
    open(['README.md', 2]);
    expect(cross('README.md')).toBeNull();
  });

  it('does not take the buttons of the row or Enter in the search away from their file', () => {
    const onPick = vi.fn();
    showFiles(DATA, onPick);
    open(['README.md', 2]);
    search('readme');
    dialog()
      .querySelector<HTMLInputElement>('input[type="search"]')!
      .dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
    expect(onPick.mock.calls).toEqual([[openHref('README.md')]]);
  });

  it('says a message of Neovim in the status line, only while the dialog is open', () => {
    noteInDialog('nothing there');
    showFiles(DATA, () => {});
    const status = () => dialog().querySelector('[role="status"]')!.textContent;
    noteInDialog('README.md closed');
    expect(status()).toBe('README.md closed');
    dialog().close();
    noteInDialog('later');
    expect(status()).toBe('README.md closed');
  });
});

describe('the buttons for the cwd and the folder of the document', () => {
  const PLACES: FilePlaces = {
    cwd: '~/repo',
    doc: '~/repo/deep/er',
    why: '',
    cwdListed: true,
    docListed: false,
    same: false,
  };
  const open = (places?: FilePlaces, cwd = '~/repo') => {
    const picks: string[] = [];
    showFiles({ cwd, list: LIST, truncated: false, places }, href => picks.push(href));
    return picks;
  };
  const button = (place: string) =>
    dialog().querySelector<HTMLButtonElement>(`button[data-place="${place}"]`)!;
  const pressed = () => ['cwd', 'doc'].map(p => button(p).getAttribute('aria-pressed'));

  it('say which folder they are and which one is listed', () => {
    open(PLACES);
    expect(button('cwd').textContent).toBe('Neovim’s cwd ~/repo');
    expect(button('doc').textContent).toBe('Folder of the document ~/repo/deep/er');
    expect(pressed()).toEqual(['true', 'false']);
    expect(button('cwd').closest('[role="group"]')!.getAttribute('aria-label')).toBeTruthy();
  });

  it('ask Neovim for their folder without naming it; the dialog stays open', () => {
    const picks = open(PLACES);
    button('doc').click();
    button('cwd').querySelector('span')!.click();
    expect(picks).toEqual([DOC_FILES_HREF, FILES_HREF]);
    expect(DOC_FILES_HREF).toBe('mdview-tab:files:doc');
    expect(dialog().open).toBe(true);
  });

  it('keep the focus when the other folder is listed', () => {
    open(PLACES);
    search('guide');
    button('doc').focus();
    open({ ...PLACES, cwdListed: false, docListed: true }, '~/repo/deep/er');
    expect(document.activeElement).toBe(button('doc'));
    expect(pressed()).toEqual(['false', 'true']);
    expect(shown()).toHaveLength(LIST.length);
  });

  it('is off without a document, says why and stays within reach', () => {
    const picks = open({ ...PLACES, doc: null, why: 'No document is open' });
    expect(button('doc').getAttribute('aria-disabled')).toBe('true');
    expect(button('doc').disabled).toBe(false);
    expect(button('doc').textContent).toContain('No document is open');
    button('doc').click();
    expect(picks).toEqual([]);
  });

  it('say when both are the same folder', () => {
    open({ ...PLACES, doc: '~/repo', docListed: true, same: true });
    expect(button('doc').textContent).toContain('the same folder');
    expect(pressed()).toEqual(['true', 'true']);
  });

  it('follow what changes in Neovim; the list and the search stay', () => {
    open({ ...PLACES, doc: null, why: 'No document is open' });
    search('guide');
    const doc = button('doc');
    updatePlaces({ ...PLACES, doc: '~/other' });
    expect(button('doc')).toBe(doc);
    expect(doc.textContent).toContain('~/other');
    expect(doc.hasAttribute('aria-disabled')).toBe(false);
    expect(shown()).toEqual(['docs/guide.md']);
  });

  it('are not there with a Neovim side that does not know them, nor before the dialog', () => {
    updatePlaces(PLACES);
    expect(dialog()).toBeNull();
    open();
    expect(button('doc').parentElement!.hidden).toBe(true);
    open(PLACES);
    expect(button('doc').parentElement!.hidden).toBe(false);
  });

  it('accept only what Neovim may send', () => {
    expect(parsePlaces(null)).toBeUndefined();
    expect(parsePlaces({ doc: '~' })).toBeUndefined();
    expect(parsePlaces({ cwd: '~', doc: false, why: 'x', docListed: true, same: true })).toEqual({
      cwd: '~',
      doc: null,
      why: 'x',
      cwdListed: false,
      docListed: false,
      same: false,
    });
    const msg = parseControl(
      JSON.stringify({ filePlaces: PLACES, files: { cwd: '~', list: [], places: PLACES } }),
    )!;
    expect(msg.filePlaces).toEqual(PLACES);
    expect(msg.files!.places).toEqual(PLACES);
  });
});
