// @vitest-environment jsdom
// tests/client/barSwitch.dom.test.ts
//
// Ctrl+ArrowLeft / Ctrl+ArrowRight (render/barSwitch.ts): which buffer of the
// group bar (or the buffer bar) the keys ask Neovim for, and when they stay
// out of the way.

import { afterEach, beforeEach, describe, it, expect, vi } from 'vitest';
import {
  applyBuffers,
  applyGroups,
  bufferHref,
  groupHref,
  type BufEntry,
  type GroupEntry,
} from '../../src/client/render/tabBar';
import { PENDING_MS, installBarSwitch } from '../../src/client/render/barSwitch';

const buf = (id: number, name: string, current = false): BufEntry => ({
  id,
  name,
  md: true,
  modified: false,
  current,
});

const GROUPS = (front: number): GroupEntry[] => [
  { id: 1000, nr: 1, current: false, buffers: [buf(9, 'other.md', true)] },
  {
    id: 1001,
    nr: 2,
    current: true,
    buffers: [
      buf(1, 'a.md', front === 1),
      buf(4, 'b.md', front === 4),
      buf(6, 'c.md', front === 6),
    ],
  },
];

let picks: string[];
let doc: Document;

beforeEach(() => {
  // A fresh document per test: the listener stays on the one it was installed on.
  doc = document.implementation.createHTMLDocument('t');
  picks = [];
  installBarSwitch(href => picks.push(href), doc);
});

afterEach(() => {
  vi.useRealTimers();
});

function press(
  key: string,
  init: KeyboardEventInit = {},
  target: EventTarget = doc.body,
): KeyboardEvent {
  const event = new KeyboardEvent('keydown', {
    key,
    ctrlKey: true,
    bubbles: true,
    cancelable: true,
    ...init,
  });
  target.dispatchEvent(event);
  return event;
}

describe('Ctrl+Arrow in the group bar', () => {
  it('asks for the next and the previous buffer of the current tab', () => {
    applyGroups(GROUPS(4), () => {}, doc);
    const right = press('ArrowRight');
    expect(right.defaultPrevented).toBe(true);
    expect(picks).toEqual([groupHref(1001, 6)]);
    // Neovim switched to c.md.
    applyGroups(GROUPS(6), () => {}, doc);
    press('ArrowLeft');
    expect(picks).toEqual([groupHref(1001, 6), groupHref(1001, 4)]);
  });

  it('wraps around at both ends', () => {
    applyGroups(GROUPS(6), () => {}, doc);
    press('ArrowRight');
    expect(picks).toEqual([groupHref(1001, 1)]);
    applyGroups(GROUPS(1), () => {}, doc);
    press('ArrowLeft');
    expect(picks).toEqual([groupHref(1001, 1), groupHref(1001, 6)]);
  });

  it('steps on from a switch Neovim has not shown yet', () => {
    applyGroups(GROUPS(1), () => {}, doc);
    press('ArrowRight');
    press('ArrowRight');
    expect(picks).toEqual([groupHref(1001, 4), groupHref(1001, 6)]);
    // Back again before Neovim answered: to the shown buffer is a switch too.
    press('ArrowLeft');
    press('ArrowLeft');
    expect(picks.slice(2)).toEqual([groupHref(1001, 4), groupHref(1001, 1)]);
  });

  it('starts from the shown buffer again once the pending switch is old', () => {
    vi.useFakeTimers();
    applyGroups(GROUPS(1), () => {}, doc);
    press('ArrowRight');
    vi.advanceTimersByTime(PENDING_MS + 1);
    // Neovim refused: a.md is still in front.
    press('ArrowRight');
    expect(picks).toEqual([groupHref(1001, 4), groupHref(1001, 4)]);
  });

  it('does nothing with a single buffer in the tab', () => {
    applyGroups(
      [{ id: 1001, nr: 1, current: true, buffers: [buf(1, 'a.md', true)] }],
      () => {},
      doc,
    );
    press('ArrowRight');
    expect(picks).toEqual([]);
  });

  it('takes the first buffer when none of the tab is in front', () => {
    applyGroups(GROUPS(0), () => {}, doc);
    press('ArrowRight');
    press('ArrowLeft');
    // The second press steps back from the pending first buffer: wraps to the last.
    expect(picks).toEqual([groupHref(1001, 1), groupHref(1001, 6)]);
  });
});

describe('Ctrl+Arrow without a group bar', () => {
  it('uses the buffer bar', () => {
    applyBuffers([buf(1, 'a.md'), buf(4, 'b.md', true)], () => {}, doc);
    press('ArrowLeft');
    expect(picks).toEqual([bufferHref(1)]);
  });

  it('does nothing without any bar', () => {
    const event = press('ArrowRight');
    expect(picks).toEqual([]);
    expect(event.defaultPrevented).toBe(false);
  });
});

describe('Ctrl+Arrow stays out of the way', () => {
  beforeEach(() => applyGroups(GROUPS(4), () => {}, doc));

  it.each([
    ['Alt', { altKey: true }],
    ['Shift', { shiftKey: true }],
    ['Meta', { metaKey: true }],
    ['no Ctrl', { ctrlKey: false }],
  ])('with %s', (_name, init) => {
    const event = press('ArrowRight', init);
    expect(picks).toEqual([]);
    expect(event.defaultPrevented).toBe(false);
  });

  it('for other keys', () => {
    press('ArrowUp');
    expect(picks).toEqual([]);
  });

  it.each(['input', 'textarea'])('in a %s', tag => {
    const field = doc.createElement(tag);
    doc.body.append(field);
    const event = press('ArrowRight', {}, field);
    expect(picks).toEqual([]);
    expect(event.defaultPrevented).toBe(false);
  });

  it('in an editable block', () => {
    const block = doc.createElement('div');
    block.setAttribute('contenteditable', 'true');
    const inner = doc.createElement('span');
    block.append(inner);
    doc.body.append(block);
    press('ArrowRight', {}, inner);
    expect(picks).toEqual([]);
  });

  it('when something else handled the key', () => {
    doc.body.addEventListener('keydown', e => e.preventDefault(), { once: true });
    // The body listener runs before the document's.
    press('ArrowRight');
    expect(picks).toEqual([]);
  });

  it('while a dialog is open', () => {
    const dialog = doc.createElement('dialog');
    dialog.setAttribute('open', '');
    const item = doc.createElement('button');
    dialog.append(item);
    doc.body.append(dialog);
    press('ArrowRight', {}, item);
    expect(picks).toEqual([]);
  });
});
