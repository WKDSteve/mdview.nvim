// @vitest-environment jsdom
// tests/client/barReorder.dom.test.ts
//
// Moving a buffer in the buffer and group bars (render/barReorder.ts): what a
// drag or Alt+Arrow sends to Neovim, and what stays a plain click.

import { afterEach, describe, it, expect, vi } from 'vitest';
import { applyBuffers, applyGroups, type BufEntry } from '../../src/client/render/tabBar';
import {
  DRAG_SLOP,
  FLIP_MS,
  FLIP_WINDOW_MS,
  LONG_PRESS_MS,
  SCROLL_SPEED,
  edgeSpeed,
  moveHref,
} from '../../src/client/render/barReorder';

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
  vi.restoreAllMocks();
  vi.useRealTimers();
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
  opts: { id?: number; primary?: boolean; type?: string } = {},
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
  Object.defineProperty(ev, 'pointerType', { value: opts.type ?? 'mouse' });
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

  it('moves within its tab only, and names the tab (its tabline order in Neovim)', () => {
    const sent: string[] = [];
    applyGroups(GROUPS, h => sent.push(h));
    layout();
    drag(entry('mdview-groupbar', 6), 250, 120);
    key(entry('mdview-groupbar', 9), 'ArrowLeft');
    expect(sent).toEqual(['mdview-tab:move:6:4:1']);
    expect(moveHref(6, 4, 1)).toBe('mdview-tab:move:6:4:1');
  });
});

/**
 * Lay out every buffer the way a browser would, also after a rebuild: 100 px
 * each in its row, shifted by the bar's scroll.
 */
function liveLayout(): void {
  vi.spyOn(HTMLElement.prototype, 'getBoundingClientRect').mockImplementation(function (
    this: HTMLElement,
  ) {
    if (!this.matches('.mdview-bufitem')) {
      return { left: 0, width: 300, right: 300, top: 0, bottom: 20, height: 20 } as DOMRect;
    }
    const row = [...(this.parentElement?.children ?? [])].filter(el =>
      el.matches('.mdview-bufitem'),
    );
    const nav = this.closest<HTMLElement>('nav');
    const left = row.indexOf(this) * 100 - (nav?.scrollLeft ?? 0);
    return { left, width: 100, right: left + 100, top: 0, bottom: 20, height: 20 } as DOMRect;
  });
}

/** Record the animations started on buffers (jsdom has no animate()). */
function recordAnimations(): { buf: string; from: string }[] {
  const seen: { buf: string; from: string }[] = [];
  Object.defineProperty(HTMLElement.prototype, 'animate', {
    configurable: true,
    value(this: HTMLElement, frames: Keyframe[], opts: KeyframeAnimationOptions) {
      expect(frames.at(-1)).toEqual({ translate: '0 0' });
      expect(opts.duration).toBe(FLIP_MS);
      seen.push({ buf: this.dataset.buf ?? '', from: String(frames[0]!.translate) });
      return {} as Animation;
    },
  });
  return seen;
}

describe('the buffers glide to their new place (FLIP)', () => {
  afterEach(() => {
    delete (HTMLElement.prototype as { animate?: unknown }).animate;
  });

  it('after a move, the rebuild lets each moved buffer glide from where it stood', () => {
    liveLayout();
    const seen = recordAnimations();
    applyBuffers(BUFS, () => {});
    key(entry('mdview-bufferbar', 4), 'ArrowLeft');
    // Neovim answers with the new order.
    applyBuffers([BUFS[1]!, BUFS[0]!, BUFS[2]!], () => {});
    expect(seen).toEqual([
      { buf: '4', from: '100px 0px' },
      { buf: '1', from: '-100px 0px' },
    ]);
  });

  it('only once, and only for the rebuild that follows the move soon', () => {
    liveLayout();
    const seen = recordAnimations();
    applyBuffers(BUFS, () => {});
    applyBuffers([BUFS[1]!, BUFS[0]!, BUFS[2]!], () => {});
    expect(seen, 'a rebuild without a move').toEqual([]);
    const now = Date.now();
    key(entry('mdview-bufferbar', 4), 'ArrowRight');
    vi.spyOn(Date, 'now').mockReturnValue(now + FLIP_WINDOW_MS + 1000);
    applyBuffers(BUFS, () => {});
    expect(seen, 'a rebuild that comes too late').toEqual([]);
  });

  it('under prefers-reduced-motion: reduce the buffers jump', () => {
    liveLayout();
    const seen = recordAnimations();
    Object.defineProperty(window, 'matchMedia', {
      configurable: true,
      value: (q: string) => ({ matches: q.includes('reduce') }) as MediaQueryList,
    });
    try {
      applyBuffers(BUFS, () => {});
      key(entry('mdview-bufferbar', 4), 'ArrowLeft');
      applyBuffers([BUFS[1]!, BUFS[0]!, BUFS[2]!], () => {});
      expect(seen).toEqual([]);
    } finally {
      delete (window as { matchMedia?: unknown }).matchMedia;
    }
  });
});

describe('the bar scrolls along while a buffer is dragged near its edge', () => {
  it('edgeSpeed: nothing in the middle, faster the deeper into a zone, capped beyond the edge', () => {
    expect(edgeSpeed(150, 0, 300, 100)).toBe(0);
    expect(edgeSpeed(250, 0, 300, 100)).toBe(SCROLL_SPEED / 2);
    expect(edgeSpeed(50, 0, 300, 100)).toBe(-SCROLL_SPEED / 2);
    expect(edgeSpeed(400, 0, 300, 100)).toBe(2 * SCROLL_SPEED);
    expect(edgeSpeed(-1000, 0, 300, 100)).toBe(-2 * SCROLL_SPEED);
    expect(edgeSpeed(10, 0, 300, 0)).toBe(0);
  });

  it('scrolls while the pointer rests at the edge, the drop place follows, and it stops with the drag', () => {
    const many = [1, 2, 3, 4, 5].map(id => buf(id, `${id}.md`));
    const sent: string[] = [];
    applyBuffers(many, h => sent.push(h));
    const nav = document.getElementById('mdview-bufferbar')!;
    let scroll = 0;
    Object.defineProperty(nav, 'scrollLeft', {
      configurable: true,
      get: () => scroll,
      set: (v: number) => {
        scroll = Math.max(0, Math.min(200, v));
      },
    });
    Object.defineProperty(nav, 'clientWidth', { configurable: true, value: 300 });
    liveLayout();
    const frames: FrameRequestCallback[] = [];
    vi.spyOn(window, 'requestAnimationFrame').mockImplementation(cb => frames.push(cb));
    vi.spyOn(window, 'cancelAnimationFrame').mockImplementation(id => {
      frames[id - 1] = () => {};
    });
    const tick = (time: number): void => {
      const cb = frames.at(-1)!;
      frames[frames.length - 1] = () => {};
      cb(time);
    };
    const b = entry('mdview-bufferbar', 1);
    pointer('pointerdown', b, 50);
    pointer('pointermove', b, 50 + DRAG_SLOP + 1);
    pointer('pointermove', b, 295);
    const drop = (): string | undefined =>
      document.querySelector<HTMLElement>('#mdview-bufferbar [data-drop]')?.dataset.buf;
    expect(drop(), 'before the buffer whose middle is right of the pointer').toBe('4');
    tick(0);
    tick(100);
    expect(scroll).toBeGreaterThan(0);
    expect(drop(), 'the buffers moved left under the resting pointer').toBe('5');
    pointer('pointerup', b, 295);
    const frozen = scroll;
    tick(200);
    expect(scroll, 'no scrolling after the drag').toBe(frozen);
    expect(sent).toEqual([moveHref(1, 5)]);
  });
});

describe('a touch drags only after a long press', () => {
  it('a press held still drags; the browser may not pan meanwhile, nor show its menu', () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    vi.spyOn(window, 'requestAnimationFrame').mockImplementation(() => 0);
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    liveLayout();
    const b = entry('mdview-bufferbar', 6);
    pointer('pointerdown', b, 250, { type: 'touch' });
    vi.advanceTimersByTime(LONG_PRESS_MS - 1);
    expect(b.parentElement!.classList.contains('mdview-bufitem-dragging')).toBe(false);
    vi.advanceTimersByTime(1);
    expect(b.parentElement!.classList.contains('mdview-bufitem-dragging')).toBe(true);
    const pan = new Event('touchmove', { cancelable: true });
    document.dispatchEvent(pan);
    expect(pan.defaultPrevented).toBe(true);
    const menu = new MouseEvent('contextmenu', { bubbles: true, cancelable: true });
    b.dispatchEvent(menu);
    expect(menu.defaultPrevented).toBe(true);
    pointer('pointermove', b, 40, { type: 'touch' });
    pointer('pointerup', b, 40, { type: 'touch' });
    b.click();
    expect(sent).toEqual([moveHref(6, 1)]);
    const after = new Event('touchmove', { cancelable: true });
    document.dispatchEvent(after);
    expect(after.defaultPrevented, 'panning is free again').toBe(false);
  });

  it('a swipe before the long press pans the bar and drags nothing', () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    liveLayout();
    const b = entry('mdview-bufferbar', 6);
    pointer('pointerdown', b, 250, { type: 'touch' });
    pointer('pointermove', b, 250 - DRAG_SLOP - 10, { type: 'touch' });
    vi.advanceTimersByTime(LONG_PRESS_MS * 2);
    expect(b.parentElement!.classList.contains('mdview-bufitem-dragging')).toBe(false);
    const pan = new Event('touchmove', { cancelable: true });
    document.dispatchEvent(pan);
    expect(pan.defaultPrevented).toBe(false);
    pointer('pointermove', b, 40, { type: 'touch' });
    pointer('pointerup', b, 40, { type: 'touch' });
    expect(sent).toEqual([]);
  });

  it('a short tap stays a click', () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    const sent: string[] = [];
    applyBuffers(BUFS, h => sent.push(h));
    const b = entry('mdview-bufferbar', 6);
    pointer('pointerdown', b, 250, { type: 'touch' });
    pointer('pointerup', b, 250, { type: 'touch' });
    b.click();
    vi.advanceTimersByTime(LONG_PRESS_MS * 2);
    expect(b.parentElement!.classList.contains('mdview-bufitem-dragging')).toBe(false);
    expect(sent).toEqual(['mdview-tab:b6']);
  });
});
