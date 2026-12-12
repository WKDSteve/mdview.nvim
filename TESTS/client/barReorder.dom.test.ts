// @vitest-environment jsdom
// tests/client/barReorder.dom.test.ts
//
// Moving a buffer in the buffer and group bars (render/barReorder.ts): what a
// drag or Alt+Arrow sends to Neovim, and what stays a plain click.

import { afterEach, describe, it, expect } from 'vitest';
import { applyBuffers, applyGroups, type BufEntry } from '../../src/client/render/tabBar';
import { DRAG_SLOP, moveHref } from '../../src/client/render/barReorder';

const buf = (id: number, name: string, current = false): BufEntry => ({
  id,
  name,
  md: true,
  modified: false,
  current,
});
const BUFS = [buf(1, 'a.md'), buf(4, 'b.md', true), buf(6, 'c.md')];

afterEach(() => {
  document.body.replaceChildren();
});

/** The buffer button of `id` in bar `bar`. */
function entry(bar: string, id: number): HTMLButtonElement {
  return document.querySelector<HTMLButtonElement>(
    `#${bar} .mdview-bufitem[data-buf="${id}"] > button:first-child`,
  )!;
}

/** Lay the items of each row out side by side, 100 px each. */
function layout(): void {
  for (const row of document.querySelectorAll('#mdview-bufferbar, .mdview-tabgroup')) {
    [...row.querySelectorAll<HTMLElement>(':scope > .mdview-bufitem')].forEach((item, i) => {
      item.getBoundingClientRect = () =>
        ({
          left: i * 100,
          width: 100,
          right: i * 100 + 100,
          top: 0,
          bottom: 20,
          height: 20,
        }) as DOMRect;
    });
  }
}

function pointer(
  type: string,
  target: Element,
  x: number,
  opts: { id?: number; primary?: boolean } = {},
): void {
  const ev = new MouseEvent(type, {
    bubbles: true,
    cancelable: true,
    clientX: x,
    clientY: 10,
    button: 0,
  });
  Object.defineProperty(ev, 'pointerId', { value: opts.id ?? 1 });
  Object.defineProperty(ev, 'isPrimary', { value: opts.primary ?? true });
  target.dispatchEvent(ev);
}

/** Drag the buffer button `from` from x `x0` to x `x1` and let go. */
function drag(from: Element, x0: number, x1: number): void {
  pointer('pointerdown', from, x0);
  pointer('pointermove', from, x0 + DRAG_SLOP + 1);
  pointer('pointermove', from, x1);
  pointer('pointerup', from, x1);
  from.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
}

function key(
  target: Element,
  k: string,
  mods: KeyboardEventInit = { altKey: true },
): KeyboardEvent {
  const ev = new KeyboardEvent('keydown', { key: k, bubbles: true, cancelable: true, ...mods });
  target.dispatchEvent(ev);
  return ev;
}

describe('moving a buffer in the buffer bar', () => {
  it('a drag over the middle of another buffer moves it before that one, and is no click', () => {
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    layout();
    drag(entry('mdview-bufferbar', 6), 250, 40);
    expect(sent).toEqual([moveHref(6, 1)]);
    expect(moveHref(6, 1)).toBe('mdview-tab:move:6:1');
  });

  it('a drag past the last buffer moves it to the end', () => {
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    layout();
    drag(entry('mdview-bufferbar', 1), 50, 290);
    expect(sent).toEqual(['mdview-tab:move:1:0']);
  });

  it('a drag that ends where it began sends nothing, nor a click', () => {
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    layout();
    drag(entry('mdview-bufferbar', 4), 150, 160);
    expect(sent).toEqual([]);
  });

  it('a press that moves less than the slop stays a click', () => {
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    layout();
    const b = entry('mdview-bufferbar', 6);
    pointer('pointerdown', b, 250);
    pointer('pointermove', b, 252);
    pointer('pointerup', b, 252);
    b.click();
    expect(sent).toEqual(['mdview-tab:b6']);
  });

  it('marks the drop place while dragging, and Escape ends the drag without a move', () => {
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    layout();
    const b = entry('mdview-bufferbar', 6);
    pointer('pointerdown', b, 250);
    pointer('pointermove', b, 260);
    pointer('pointermove', b, 40);
    const item1 = document.querySelector<HTMLElement>('#mdview-bufferbar [data-buf="1"]')!;
    expect(item1.dataset.drop).toBe('before');
    expect(b.parentElement!.classList.contains('mdview-bufitem-dragging')).toBe(true);
    key(document.body, 'Escape', {});
    expect(document.querySelector('[data-drop]')).toBeNull();
    pointer('pointerup', b, 40);
    b.click();
    expect(sent).toEqual([]);
    // The next click is a click again.
    entry('mdview-bufferbar', 1).click();
    expect(sent).toEqual(['mdview-tab:b1']);
  });

  it('a second pointer or the × does not start a drag', () => {
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    layout();
    const b = entry('mdview-bufferbar', 6);
    pointer('pointerdown', b, 250, { primary: false });
    pointer('pointermove', b, 40, { primary: false });
    pointer('pointerup', b, 40, { primary: false });
    const close = document.querySelector('#mdview-bufferbar [data-buf="1"] .mdview-tab-close')!;
    pointer('pointerdown', close, 90);
    pointer('pointermove', close, 290);
    pointer('pointerup', close, 290);
    expect(sent).toEqual([]);
  });

  it('Alt+ArrowLeft and Alt+ArrowRight move one place, and say so', () => {
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    const ev = key(entry('mdview-bufferbar', 4), 'ArrowLeft');
    expect(ev.defaultPrevented).toBe(true);
    key(entry('mdview-bufferbar', 4), 'ArrowRight');
    key(entry('mdview-bufferbar', 1), 'ArrowRight');
    expect(sent).toEqual(['mdview-tab:move:4:1', 'mdview-tab:move:4:0', 'mdview-tab:move:1:6']);
    const live = document.getElementById('mdview-bar-announce')!;
    expect(live.getAttribute('aria-live')).toBe('polite');
    expect(live.textContent).toBe('Moved a.md before c.md');
  });

  it('Alt+Arrow at the edge, or a plain arrow, sends nothing', () => {
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    key(entry('mdview-bufferbar', 1), 'ArrowLeft');
    key(entry('mdview-bufferbar', 6), 'ArrowRight');
    key(entry('mdview-bufferbar', 4), 'ArrowLeft', {});
    key(entry('mdview-bufferbar', 4), 'ArrowLeft', { altKey: true, shiftKey: true });
    expect(sent).toEqual([]);
  });
});

describe('moving a buffer in the group bar', () => {
  const GROUPS = [
    {
      id: 1,
      nr: 1,
      current: true,
      buffers: [buf(1, 'a.md', true), buf(4, 'b.md'), buf(6, 'c.md')],
    },
    { id: 2, nr: 2, current: false, buffers: [buf(9, 'd.md', true)] },
  ];

  it('moves within its tab only', () => {
    const sent: string[] = [];
    applyGroups(GROUPS, h => sent.push(h));
    layout();
    drag(entry('mdview-groupbar', 6), 250, 120);
    key(entry('mdview-groupbar', 9), 'ArrowLeft');
    expect(sent).toEqual(['mdview-tab:move:6:4']);
  });
});
