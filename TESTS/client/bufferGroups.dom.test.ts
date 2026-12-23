// @vitest-environment jsdom
// tests/client/bufferGroups.dom.test.ts
//
// Open files that belong together (render/tabBar.ts, render/filePicker.ts): what
// the bars and the file dialog accept as a group, and how they show it. The
// group's label goes in as text and the color as a number, never as markup.

import { afterEach, beforeAll, describe, expect, it } from 'vitest';
import {
  GROUP_COLORS,
  applyBuffers,
  applyGroups,
  parseBufGroup,
  parseBuffers,
  type BufEntry,
} from '../../src/client/render/tabBar';
import { parseOpenFiles, showFiles, updateOpenFiles } from '../../src/client/render/filePicker';

beforeAll(() => {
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
  document.body.innerHTML = '';
  document.body.className = '';
});

const BUFS: BufEntry[] = [
  {
    id: 1,
    name: 'a.md',
    md: true,
    modified: false,
    current: true,
    group: { label: 'Alpha', color: 1 },
  },
  {
    id: 2,
    name: 'b.md',
    md: true,
    modified: false,
    current: false,
    group: { label: 'Beta', color: 2 },
  },
  { id: 3, name: 'c.md', md: true, modified: false, current: false },
];

describe('parseBufGroup', () => {
  it('takes a label and a color of the palette, nothing else', () => {
    expect(parseBufGroup({ label: 'Case', color: 3, css: 'x' })).toEqual({
      label: 'Case',
      color: 3,
    });
    expect(parseBufGroup({ label: 'x', color: 0 })).toBeUndefined();
    expect(parseBufGroup({ label: 'x', color: GROUP_COLORS + 1 })).toBeUndefined();
    expect(parseBufGroup({ label: 'x', color: 1.5 })).toBeUndefined();
    expect(parseBufGroup({ label: '', color: 1 })).toBeUndefined();
    expect(parseBufGroup({ label: 5, color: 1 })).toBeUndefined();
    expect(parseBufGroup('red')).toBeUndefined();
    expect(parseBufGroup(null)).toBeUndefined();
  });

  it('cuts a long label', () => {
    expect(parseBufGroup({ label: 'x'.repeat(500), color: 1 })?.label.length).toBe(120);
  });

  it('is left out of an entry when broken, and an older Neovim side sends none', () => {
    const [a, b] = parseBuffers([
      { id: 1, name: 'a', group: { label: 'L', color: 2 } },
      { id: 2, name: 'b', group: { label: 'L', color: 99 } },
    ]) as BufEntry[];
    expect(a.group).toEqual({ label: 'L', color: 2 });
    expect('group' in b).toBe(false);
  });
});

describe('the bars', () => {
  it('mark a grouped buffer with its color and name the group in the title and for screen readers', () => {
    applyBuffers(BUFS, () => {});
    const [a, b, c] = [
      ...document.querySelectorAll<HTMLButtonElement>(
        '#mdview-bufferbar button[data-buf]:not(.mdview-tab-close)',
      ),
    ];
    expect(a.dataset.groupColor).toBe('1');
    expect(b.dataset.groupColor).toBe('2');
    expect(c.dataset.groupColor).toBeUndefined();
    expect(a.title).toContain('(group: Alpha)');
    expect(c.title).not.toContain('group');
    expect(a.querySelector('.mdview-sr-only')?.textContent).toBe(', group: Alpha');
    expect(c.querySelector('.mdview-sr-only')).toBeNull();
  });

  it('show the same in the group bar', () => {
    applyGroups([{ id: 1, nr: 1, current: true, buffers: BUFS }], () => {});
    const a = document.querySelector<HTMLButtonElement>('#mdview-groupbar button[data-buf="1"]')!;
    expect(a.dataset.groupColor).toBe('1');
    expect(a.title).toContain('(group: Alpha)');
  });

  it('set a label as text, never as markup', () => {
    applyBuffers(
      [
        {
          id: 1,
          name: 'a.md',
          md: true,
          modified: false,
          current: false,
          group: { label: '<img src=x onerror=1>', color: 1 },
        },
      ],
      () => {},
    );
    expect(document.querySelector('#mdview-bufferbar img')).toBeNull();
    expect(document.querySelector('.mdview-sr-only')?.textContent).toContain('<img');
  });

  it('look as before without any group', () => {
    applyBuffers(
      BUFS.map(({ group: _g, ...rest }) => rest),
      () => {},
    );
    expect(document.querySelector('[data-group-color]')).toBeNull();
    expect(document.querySelector('.mdview-sr-only')).toBeNull();
  });
});

describe('the file dialog', () => {
  it('marks the row of an open file with its group and takes it away again', () => {
    showFiles({ cwd: '~', list: ['a.md', 'b.md'], truncated: false }, () => {});
    const open = parseOpenFiles({
      cwd: '~',
      open: [{ path: 'a.md', id: 1, modified: false, group: { label: 'Alpha', color: 4 } }],
    })!;
    updateOpenFiles(open);
    const row = (name: string) =>
      document
        .querySelector<HTMLElement>(`.mdview-filepicker-file[data-path="${name}"]`)!
        .closest('li')!;
    expect(row('a.md').dataset.groupColor).toBe('4');
    const file = row('a.md').querySelector<HTMLElement>('.mdview-filepicker-file')!;
    expect(file.title).toContain('(group: Alpha)');
    expect(file.querySelector('.mdview-filepicker-group')?.textContent).toBe(', group: Alpha');
    expect(row('b.md').dataset.groupColor).toBeUndefined();
    updateOpenFiles({ cwd: '~', open: [{ path: 'a.md', id: 1, modified: false }] });
    expect(row('a.md').dataset.groupColor).toBeUndefined();
    expect(file.querySelector('.mdview-filepicker-group')).toBeNull();
    expect(file.title).not.toContain('group');
  });
});
