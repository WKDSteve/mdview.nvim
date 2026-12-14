// src/client/render/barReorder.ts
//
// Moving a buffer in the buffer and group bars, by dragging it or with
// Alt+ArrowLeft / Alt+ArrowRight on its button. The bar does not reorder
// itself: it asks Neovim, through the /nav bridge, with
// "mdview-tab:move:<buf>:<before>" (<before> 0: to the end), and shows the
// order Neovim sends back, the same in both bars.
//
// Dragging: the first pointer only, primary button, on a buffer's button (not
// its ×). It starts after DRAG_SLOP px of movement, so a click stays a click;
// the pointer is captured, so the drag goes on outside the bar. The drop place
// is found from the layout midpoints of the other buffers in the same row (in
// the group bar: the same tab) and marked with data-drop on a buffer. Escape,
// or a pointercancel, ends it without a move; the click that follows a drag is
// swallowed. Near the bar's left or right edge the bar scrolls along (a
// requestAnimationFrame loop, faster the deeper the pointer is in the edge
// zone), and the drop place follows.
//
// Touch: a swipe keeps panning the bar. A press held LONG_PRESS_MS without
// moving starts the drag instead; from then on a non-passive touchmove
// listener keeps the browser from panning, and the long-press menu is held
// back.
//
// Motion: the bar is rebuilt from the order Neovim sends back, so the items
// cannot be moved in place. A move remembers where each buffer stood
// (snapshotBars); the next rebuild within FLIP_WINDOW_MS lets every buffer
// glide from there to its new place (flipBar, translate through animate()).
// Under prefers-reduced-motion: reduce they jump.

import { TAB_HREF_PREFIX } from './tabBar';

/** Movement in px before a press on a buffer becomes a drag. */
export const DRAG_SLOP = 5;
/** How long a touch must rest on a buffer before it drags it. */
export const LONG_PRESS_MS = 400;
/** The rebuild that shows a move must come this soon to be animated. */
export const FLIP_WINDOW_MS = 1500;
/** How long a buffer glides to its new place. */
export const FLIP_MS = 160;
/** Auto-scroll speed in px/s at the full depth of an edge zone (it grows up to twice that beyond the edge). */
export const SCROLL_SPEED = 600;
const BARS = ['mdview-bufferbar', 'mdview-groupbar'];
const ITEM = '.mdview-bufitem';
const DRAGGING_CLASS = 'mdview-bufitem-dragging';
const ANNOUNCE_ID = 'mdview-bar-announce';

/**
 * The href that moves buffer `buf` before buffer `before` (0 or undefined: to
 * the end). `tab`: the group bar's row it was moved in, whose tabline order in
 * Neovim (`vim.t.bufs`) it moves in too; none for the buffer bar.
 */
export function moveHref(buf: number, before?: number, tab?: number): string {
  const base = `${TAB_HREF_PREFIX}move:${buf}:${before ?? 0}`;
  return tab === undefined ? base : `${base}:${tab}`;
}

function bufOf(item: Element | null | undefined): number | undefined {
  const n = Number((item as HTMLElement | null | undefined)?.dataset?.buf);
  return Number.isInteger(n) && n > 0 ? n : undefined;
}

function nameOf(item: Element | null | undefined): string {
  return item?.querySelector('.mdview-tab-name')?.textContent ?? '';
}

/** The buffers of the row `item` stands in: its siblings that are buffers. */
function rowOf(item: Element): HTMLElement[] {
  return Array.from(item.parentElement?.children ?? []).filter((el): el is HTMLElement =>
    el.matches(ITEM),
  );
}

/** Which buffer `item` is in its bar: its tab (group bar) and its buffer. */
function keyOf(item: HTMLElement): string {
  return `${item.closest<HTMLElement>('[data-tab]')?.dataset.tab ?? ''}:${item.dataset.buf ?? ''}`;
}

const snapshots = new WeakMap<HTMLElement, { at: number; rects: Map<string, DOMRect> }>();

/** Remember where every buffer of the buffer and group bars stands, for the rebuild a move causes. */
export function snapshotBars(doc: Document): void {
  const at = Date.now();
  for (const id of BARS) {
    const nav = doc.getElementById(id);
    if (!nav) continue;
    const rects = new Map<string, DOMRect>();
    for (const item of Array.from(nav.querySelectorAll<HTMLElement>(ITEM))) {
      rects.set(keyOf(item), item.getBoundingClientRect());
    }
    snapshots.set(nav, { at, rects });
  }
}

function reducedMotion(doc: Document): boolean {
  return doc.defaultView?.matchMedia?.('(prefers-reduced-motion: reduce)').matches === true;
}

/**
 * After bar `nav` was rebuilt: if a move asked for it just before, let each
 * buffer glide from where it stood to where it stands now.
 */
export function flipBar(nav: HTMLElement): void {
  const snap = snapshots.get(nav);
  if (!snap) return;
  snapshots.delete(nav);
  const doc = nav.ownerDocument;
  if (Date.now() - snap.at > FLIP_WINDOW_MS || reducedMotion(doc)) return;
  for (const item of Array.from(nav.querySelectorAll<HTMLElement>(ITEM))) {
    const old = snap.rects.get(keyOf(item));
    if (!old || typeof item.animate !== 'function') continue;
    const now = item.getBoundingClientRect();
    const dx = old.left - now.left;
    const dy = old.top - now.top;
    if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5) continue;
    item.animate([{ translate: `${dx}px ${dy}px` }, { translate: '0 0' }], {
      duration: FLIP_MS,
      easing: 'ease-out',
    });
  }
}

/**
 * Signed auto-scroll speed in px/s for a pointer at `x` in a bar from `left`
 * to `right` with edge zones `zone` px wide: negative to the left, 0 outside
 * the zones. It grows with the depth into a zone, up to twice SCROLL_SPEED
 * beyond the edge.
 */
export function edgeSpeed(x: number, left: number, right: number, zone: number): number {
  if (zone <= 0) return 0;
  const depth = (d: number): number => Math.min(2, d / zone) * SCROLL_SPEED;
  if (x < left + zone) return -depth(left + zone - x);
  if (x > right - zone) return depth(x - (right - zone));
  return 0;
}

/** Tell a screen reader what moved; the text stays out of sight. */
function announce(doc: Document, text: string): void {
  let el = doc.getElementById(ANNOUNCE_ID);
  if (!el) {
    el = doc.createElement('div');
    el.id = ANNOUNCE_ID;
    el.className = 'mdview-sr-only';
    el.setAttribute('role', 'status');
    el.setAttribute('aria-live', 'polite');
    doc.body.append(el);
  }
  el.textContent = text;
}

/** The live region, made at boot so its first change is announced. */
export function initBarAnnounce(doc: Document = document): void {
  announce(doc, '');
}

/**
 * Ask to put `item` before `before` (null: at the end of its row). Nothing is
 * sent when it would stay where it is.
 */
function request(
  item: HTMLElement,
  before: HTMLElement | null,
  onPick: (href: string) => void,
): boolean {
  const row = rowOf(item);
  const at = row.indexOf(item);
  const next = row[at + 1] ?? null;
  if (before === item || before === next) return false;
  const buf = bufOf(item);
  if (buf === undefined) return false;
  // At the end of a group in the group bar: before the buffer that follows the
  // group's last one would be a guess; the end of the whole order keeps it last
  // in its group too.
  const doc = item.ownerDocument;
  snapshotBars(doc);
  const tab = Number(item.closest<HTMLElement>('[data-tab]')?.dataset.tab);
  onPick(moveHref(buf, bufOf(before), Number.isInteger(tab) && tab > 0 ? tab : undefined));
  announce(
    doc,
    before ? `Moved ${nameOf(item)} before ${nameOf(before)}` : `Moved ${nameOf(item)} to the end`,
  );
  return true;
}

/** Install dragging and Alt+Arrow moves on the bar `nav`. */
export function installReorder(nav: HTMLElement, onPick: (href: string) => void): void {
  const doc = nav.ownerDocument;

  nav.addEventListener('keydown', event => {
    if (!event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    const button = (event.target as Element | null)?.closest?.(`${ITEM} > button:first-child`);
    const item = button?.parentElement;
    if (!item || !nav.contains(item)) return;
    event.preventDefault();
    const row = rowOf(item);
    const at = row.indexOf(item);
    if (event.key === 'ArrowLeft') {
      if (at > 0) request(item, row[at - 1]!, onPick);
    } else if (at < row.length - 1) {
      request(item, row[at + 2] ?? null, onPick);
    }
  });

  const win = doc.defaultView;
  let drag: {
    pointer: number;
    item: HTMLElement;
    x: number;
    y: number;
    on: boolean;
    before: HTMLElement | null;
    /** A touch: it waits for the long press. */
    touch: boolean;
    /** The pointer's last x, for the drop place after an auto-scroll step. */
    lastX: number;
    press?: number;
    frame?: number;
    frameAt?: number;
  } | null = null;
  let swallowClick = false;

  const unmark = (): void => {
    nav.querySelectorAll('[data-drop]').forEach(el => el.removeAttribute('data-drop'));
  };
  // Once a touch drags, the browser must not pan the bar under it.
  const holdPan = (event: TouchEvent): void => {
    if (event.cancelable) event.preventDefault();
  };
  const end = (): void => {
    if (!drag) return;
    drag.item.classList.remove(DRAGGING_CLASS);
    if (drag.item.hasPointerCapture?.(drag.pointer)) drag.item.releasePointerCapture(drag.pointer);
    if (drag.press !== undefined) win?.clearTimeout(drag.press);
    if (drag.frame !== undefined) win?.cancelAnimationFrame?.(drag.frame);
    unmark();
    drag = null;
    doc.removeEventListener('keydown', onEscape, true);
    doc.removeEventListener('touchmove', holdPan);
  };
  const onEscape = (event: KeyboardEvent): void => {
    if (event.key !== 'Escape' || !drag) return;
    event.preventDefault();
    event.stopPropagation();
    swallowClick = drag.on;
    end();
  };

  /** The buffer of `item`'s row that the pointer at `x` would drop before (null: the end). */
  const dropBefore = (item: HTMLElement, x: number): HTMLElement | null => {
    for (const other of rowOf(item)) {
      if (other === item) continue;
      const box = other.getBoundingClientRect();
      if (x < box.left + box.width / 2) return other;
    }
    return null;
  };

  /** Mark where the dragged buffer would go for the pointer at `x`. */
  const mark = (x: number): void => {
    if (!drag) return;
    const before = dropBefore(drag.item, x);
    drag.before = before;
    unmark();
    const row = rowOf(drag.item);
    const at = row.indexOf(drag.item);
    const stays = before === row[at + 1] || (before === null && at === row.length - 1);
    if (stays) return;
    if (before) before.dataset.drop = 'before';
    else {
      const last = row.filter(el => el !== drag!.item).at(-1);
      if (last) last.dataset.drop = 'after';
    }
  };

  /** One auto-scroll step: scroll the bar by the edge speed for the time since the last frame. */
  const scrollStep = (time: number): void => {
    if (!drag?.on) return;
    const box = nav.getBoundingClientRect();
    const zone = Math.min(drag.item.getBoundingClientRect().width, nav.clientWidth / 3);
    const speed = edgeSpeed(drag.lastX, box.left, box.right, zone);
    const dt = drag.frameAt === undefined ? 0 : Math.min(0.1, (time - drag.frameAt) / 1000);
    drag.frameAt = time;
    if (speed !== 0 && dt > 0) {
      const from = nav.scrollLeft;
      nav.scrollLeft = from + speed * dt;
      // The pointer did not move, the buffers did: the drop place follows.
      if (nav.scrollLeft !== from) mark(Math.min(Math.max(drag.lastX, box.left), box.right));
    }
    drag.frame = win?.requestAnimationFrame?.(scrollStep);
  };

  /** The press became a drag. */
  const start = (): void => {
    if (!drag) return;
    drag.on = true;
    try {
      drag.item.setPointerCapture?.(drag.pointer);
    } catch {
      // A pointer that is no longer active: the drag goes on without capture.
    }
    drag.item.classList.add(DRAGGING_CLASS);
    if (drag.touch) doc.addEventListener('touchmove', holdPan, { passive: false });
    drag.frame = win?.requestAnimationFrame?.(scrollStep);
  };

  // The long press that starts a touch drag would open the browser's menu.
  nav.addEventListener('contextmenu', event => {
    if (drag?.touch) event.preventDefault();
  });

  nav.addEventListener('pointerdown', event => {
    if (drag) return;
    // A drag whose click never came (released outside) must not swallow this one.
    swallowClick = false;
    if (!event.isPrimary || event.button !== 0) return;
    const button = (event.target as Element | null)?.closest?.(`${ITEM} > button:first-child`);
    const item = button?.parentElement;
    if (!item || !nav.contains(item)) return;
    const touch = event.pointerType === 'touch';
    drag = {
      pointer: event.pointerId,
      item,
      x: event.clientX,
      y: event.clientY,
      on: false,
      before: null,
      touch,
      lastX: event.clientX,
    };
    if (touch) {
      drag.press = win?.setTimeout(() => {
        if (!drag || drag.on) return;
        drag.press = undefined;
        if (!drag.item.isConnected) {
          end();
          return;
        }
        start();
        mark(drag.lastX);
      }, LONG_PRESS_MS);
    }
    doc.addEventListener('keydown', onEscape, true);
  });

  nav.addEventListener('pointermove', event => {
    if (!drag || event.pointerId !== drag.pointer) return;
    if (!drag.item.isConnected) {
      // The bar was rebuilt under the drag (Neovim sent new lists).
      end();
      return;
    }
    drag.lastX = event.clientX;
    if (!drag.on) {
      if (Math.hypot(event.clientX - drag.x, event.clientY - drag.y) < DRAG_SLOP) return;
      // A touch that moves before the long press is a swipe: the bar pans.
      if (drag.touch) {
        end();
        return;
      }
      start();
    }
    event.preventDefault();
    mark(event.clientX);
  });

  nav.addEventListener('pointerup', event => {
    if (!drag || event.pointerId !== drag.pointer) return;
    const { item, on, before } = drag;
    end();
    if (!on) return;
    swallowClick = true;
    if (item.isConnected) request(item, before, onPick);
  });

  nav.addEventListener('pointercancel', event => {
    if (drag && event.pointerId === drag.pointer) end();
  });

  // The click a drag ends with is not a pick.
  nav.addEventListener(
    'click',
    event => {
      if (!swallowClick) return;
      swallowClick = false;
      event.stopImmediatePropagation();
      event.preventDefault();
    },
    true,
  );
}
