// @vitest-environment jsdom
// tests/client/bufferBar.dom.test.ts
//
// The buffer bar and the group bar (render/tabBar.ts), and "Open in a new
// Neovim buffer" in the Copy menu (render/newBuffer.ts): what they accept from
// Neovim, what they show, and what a click sends back.

import { afterEach, describe, it, expect, vi } from 'vitest';
import {
  applyBuffers,
  applyGroups,
  applyTabs,
  bufferHref,
  groupHref,
  MAX_BUFS,
  parseBuffers,
  parseGroups,
  tabHref,
  type BufEntry,
  type GroupEntry,
} from '../../src/client/render/tabBar';
import { parseControl } from '../../src/client/render/controlMessage';
import { newBufferHref, selectedLines } from '../../src/client/render/newBuffer';
import { installCopyMenu } from '../../src/client/render/copyMenu';

const BUFS: BufEntry[] = [
  { id: 1, name: 'README.md', md: true, modified: false, current: false },
  { id: 4, name: 'notes.md', md: true, modified: true, current: true },
  { id: 6, name: 'main.lua', md: false, modified: false, current: false },
];

const GROUPS: GroupEntry[] = [
  {
    id: 1,
    nr: 1,
    current: false,
    buffers: [
      { id: 1, name: 'README.md', md: true, modified: false, current: true },
      { id: 6, name: 'main.lua', md: false, modified: false, current: false },
    ],
  },
  {
    id: 3,
    nr: 2,
    current: true,
    buffers: [
      { id: 4, name: 'notes.md', md: true, modified: true, current: true },
      { id: 1, name: 'README.md', md: true, modified: false, current: false },
    ],
  },
];

function buttonsOf(id: string): HTMLButtonElement[] {
  return [...document.querySelectorAll<HTMLButtonElement>(`#${id} button`)];
}

afterEach(() => {
  document.body.innerHTML = '';
  document.body.className = '';
});

describe('parseBuffers and parseGroups', () => {
  it('keep well-formed entries and drop broken ones', () => {
    expect(
      parseBuffers([
        { id: 2, name: 'a.md', md: true, modified: 'yes', current: true },
        { id: 0, name: 'zero.md' },
        { id: 3 },
        null,
      ]),
    ).toEqual([{ id: 2, name: 'a.md', md: true, modified: false, current: true }]);
    expect(
      parseGroups([
        {
          id: 5,
          nr: 1,
          current: true,
          buffers: [
            { id: 2, name: 'a.md' },
            { id: -1, name: 'x' },
          ],
        },
        { id: 6, nr: 2, buffers: 'no' },
        { id: 7 },
      ]),
    ).toEqual([
      {
        id: 5,
        nr: 1,
        current: true,
        buffers: [{ id: 2, name: 'a.md', md: false, modified: false, current: false }],
      },
      { id: 6, nr: 2, current: false, buffers: [] },
    ]);
  });

  it('are false to remove a bar, undefined for anything else, and capped', () => {
    expect(parseBuffers(false)).toBe(false);
    expect(parseGroups(false)).toBe(false);
    expect(parseBuffers({})).toBeUndefined();
    expect(parseGroups('x')).toBeUndefined();
    const many = Array.from({ length: MAX_BUFS + 5 }, (_, i) => ({ id: i + 1, name: 'b' }));
    expect(parseBuffers(many)).toHaveLength(MAX_BUFS);
  });

  it('come through the control message', () => {
    const msg = parseControl(
      '{"buffers":[{"id":2,"name":"a.md","md":true,"modified":false,"current":true}],"groups":false}',
    )!;
    expect(msg.buffers).toHaveLength(1);
    expect(msg.groups).toBe(false);
    expect(msg.tabs).toBeUndefined();
  });
});

describe('applyBuffers', () => {
  it('shows one button per buffer, the current one marked, a modified one with a +', () => {
    document.body.innerHTML = '<div id="mdview-root"></div>';
    applyBuffers(BUFS, () => {});
    const nav = document.getElementById('mdview-bufferbar')!;
    expect(nav.tagName).toBe('NAV');
    expect(nav.getAttribute('aria-label')).toBe('Neovim buffers');
    expect(document.body.firstElementChild).toBe(nav);
    expect(document.body.classList.contains('mdview-tabbar-on')).toBe(true);
    const buttons = buttonsOf('mdview-bufferbar');
    expect(buttons.map(b => b.textContent)).toEqual(['README.md', 'notes.md +', 'main.lua']);
    expect(buttons.map(b => b.getAttribute('aria-current'))).toEqual([null, 'true', null]);
    expect(buttons[1].title).toContain('modified');
    expect(buttons[2].classList.contains('mdview-tab-other')).toBe(true);
  });

  it('sends the href of a clicked buffer, nothing for the current one', () => {
    const pick = vi.fn();
    applyBuffers(BUFS, pick);
    const buttons = buttonsOf('mdview-bufferbar');
    buttons[0].click();
    buttons[1].click();
    (buttons[2].querySelector('.mdview-tab-name') as HTMLElement).click();
    expect(pick.mock.calls).toEqual([[bufferHref(1)], [bufferHref(6)]]);
  });

  it('stacks under the tab bar and above the group bar, whatever came first', () => {
    document.body.innerHTML = '<div id="mdview-root"></div>';
    applyGroups(GROUPS, () => {});
    applyBuffers(BUFS, () => {});
    applyTabs([{ id: 1, nr: 1, name: 'a.md', md: true, current: true }], () => {});
    expect([...document.body.children].map(e => e.id)).toEqual([
      'mdview-tabbar',
      'mdview-bufferbar',
      'mdview-groupbar',
      'mdview-root',
    ]);
    applyTabs(false, () => {});
    expect(document.body.classList.contains('mdview-tabbar-on')).toBe(true);
    applyBuffers(false, () => {});
    applyGroups([], () => {});
    expect(document.body.classList.contains('mdview-tabbar-on')).toBe(false);
    expect([...document.body.children].map(e => e.id)).toEqual(['mdview-root']);
  });

  it('shows names as text, never as markup', () => {
    applyBuffers(
      [{ id: 1, name: '<img src=x onerror=alert(1)>', md: true, modified: false, current: true }],
      () => {},
    );
    expect(document.querySelector('#mdview-bufferbar img')).toBeNull();
  });
});

describe('applyGroups', () => {
  it('shows each tab as a labelled group: its number, then its buffers', () => {
    applyGroups(GROUPS, () => {});
    const groups = [...document.querySelectorAll<HTMLElement>('#mdview-groupbar [role="group"]')];
    expect(groups.map(g => g.getAttribute('aria-label'))).toEqual(['Tab 1', 'Tab 2']);
    expect(groups[1].classList.contains('mdview-tabgroup-current')).toBe(true);
    expect([...groups[0].querySelectorAll('button')].map(b => b.textContent)).toEqual([
      '1',
      'README.md',
      'main.lua',
    ]);
  });

  it('marks current only the buffer in front of the current tab', () => {
    applyGroups(GROUPS, () => {});
    const current = [...document.querySelectorAll('#mdview-groupbar [aria-current="true"]')];
    expect(current.map(b => b.textContent)).toEqual(['2', 'notes.md +']);
    // In the other tab the buffer in front is marked, but can be clicked.
    const front = document.querySelector('#mdview-groupbar .mdview-tab-front')!;
    expect(front.textContent).toBe('README.md');
    expect(front.getAttribute('aria-current')).toBeNull();
  });

  it('sends tab and buffer of a clicked buffer, the tab of a clicked number', () => {
    const pick = vi.fn();
    applyGroups(GROUPS, pick);
    const buttons = buttonsOf('mdview-groupbar');
    // 1, README.md, main.lua | 2 (current), notes.md (current), README.md
    buttons.forEach(b => b.click());
    expect(pick.mock.calls).toEqual([
      [tabHref(1)],
      [groupHref(1, 1)],
      [groupHref(1, 6)],
      [groupHref(3, 1)],
    ]);
  });
});

describe('the /nav hrefs', () => {
  it('match what Neovim looks for', () => {
    expect(bufferHref(12)).toBe('mdview-tab:b12');
    expect(groupHref(3, 12)).toBe('mdview-tab:3/12');
    expect(newBufferHref(null, 'C:/x/a.md')).toBe('mdview-newbuf:0:0:C:/x/a.md');
    expect(newBufferHref({ first: 3, last: 7 }, null)).toBe('mdview-newbuf:3:7:');
  });
});

describe('selectedLines', () => {
  const DOC = `
    <h1 data-sourcepos="1:1-1:7"><span data-sp="1:3:1:7">Title</span></h1>
    <ul data-sourcepos="3:1-5:5">
      <li data-sourcepos="3:1-3:5"><span data-sp="3:3:3:5">one</span></li>
      <li data-sourcepos="4:1-4:5"><span data-sp="4:3:4:5">two</span></li>
      <li data-sourcepos="5:1-5:5"><span data-sp="5:3:5:5">six</span></li>
    </ul>
    <p data-sourcepos="7:1-8:4"><span data-sp="7:1:7:4">four</span> <span data-sp="8:1:8:4">five</span></p>`;

  function select(container: HTMLElement, from: Node, fromOff: number, to: Node, toOff: number) {
    const sel = document.getSelection()!;
    sel.removeAllRanges();
    const range = document.createRange();
    range.setStart(from, fromOff);
    range.setEnd(to, toOff);
    sel.addRange(range);
    return selectedLines(container, sel);
  }

  function setup(): HTMLElement {
    document.body.innerHTML = `<div id="mdview-root">${DOC}</div>`;
    return document.getElementById('mdview-root')!;
  }

  const span = (sp: string): Text =>
    document.querySelector(`span[data-sp="${sp}"]`)!.firstChild as Text;

  it('takes the lines of the innermost elements, not of the list around them', () => {
    const root = setup();
    expect(select(root, span('3:3:3:5'), 1, span('4:3:4:5'), 2)).toEqual({ first: 3, last: 4 });
  });

  it('takes only the lines of the runs a selection inside a paragraph touches', () => {
    const root = setup();
    expect(select(root, span('8:1:8:4'), 0, span('8:1:8:4'), 3)).toEqual({ first: 8, last: 8 });
  });

  it('spans blocks, and a triple click ending at the next block leaves that block out', () => {
    const root = setup();
    const h1 = root.querySelector('h1')!;
    const ul = root.querySelector('ul')!;
    expect(select(root, span('1:3:1:7'), 0, ul, 0)).toEqual({ first: 1, last: 1 });
    expect(select(root, h1, 0, span('5:3:5:5'), 1)).toEqual({ first: 1, last: 5 });
  });

  it('is null without a selection or outside the document', () => {
    const root = setup();
    expect(selectedLines(root, null)).toBeNull();
    document.body.insertAdjacentHTML('beforeend', '<p id="out">outside</p>');
    const out = document.getElementById('out')!.firstChild!;
    expect(select(root, out, 0, out, 3)).toBeNull();
  });
});

describe('Open in a new Neovim buffer', () => {
  function setup(newBuffer?: (lines: unknown) => void) {
    document.body.innerHTML =
      '<div id="mdview-root"><p data-sourcepos="2:1-2:5"><span data-sp="2:1:2:5">hello</span></p></div>';
    const root = document.getElementById('mdview-root')!;
    const notify = vi.fn();
    installCopyMenu(root, { notify, write: vi.fn(), newBuffer });
    const item = document.querySelector<HTMLButtonElement>(
      '.mdview-copy-menu [data-action="new-buffer"]',
    );
    return { root, notify, item };
  }

  it('is in the menu only when it can be sent', () => {
    expect(setup().item).toBeNull();
    expect(setup(() => {}).item?.getAttribute('role')).toBe('menuitem');
  });

  it('asks for the whole document without a selection, for the selected lines with one', () => {
    const newBuffer = vi.fn();
    const { root, item } = setup(newBuffer);
    const button = document.querySelector<HTMLButtonElement>('.mdview-copy-button')!;
    document.getSelection()!.removeAllRanges();
    button.click();
    item!.click();
    const text = root.querySelector('span')!.firstChild!;
    const range = document.createRange();
    range.setStart(text, 0);
    range.setEnd(text, 3);
    document.getSelection()!.removeAllRanges();
    document.getSelection()!.addRange(range);
    button.click();
    item!.click();
    expect(newBuffer.mock.calls).toEqual([[null], [{ first: 2, last: 2 }]]);
  });
});
