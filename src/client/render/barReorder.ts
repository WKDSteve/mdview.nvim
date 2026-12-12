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
// swallowed.

import { TAB_HREF_PREFIX } from './tabBar';

/** Movement in px before a press on a buffer becomes a drag. */
export const DRAG_SLOP = 5;
const ITEM = '.mdview-bufitem';
const DRAGGING_CLASS = 'mdview-bufitem-dragging';
const ANNOUNCE_ID = 'mdview-bar-announce';

/** The href that moves buffer `buf` before buffer `before` (0 or undefined: to the end). */
export function moveHref(buf: number, before?: number): string {
  return `${TAB_HREF_PREFIX}move:${buf}:${before ?? 0}`;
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
  onPick(moveHref(buf, bufOf(before)));
  const doc = item.ownerDocument;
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

  let drag: {
    pointer: number;
    item: HTMLElement;
    x: number;
    y: number;
    on: boolean;
    before: HTMLElement | null;
  } | null = null;
  let swallowClick = false;

  const unmark = (): void => {
    nav.querySelectorAll('[data-drop]').forEach(el => el.removeAttribute('data-drop'));
  };
  const end = (): void => {
    if (!drag) return;
    drag.item.classList.remove(DRAGGING_CLASS);
    if (drag.item.hasPointerCapture?.(drag.pointer)) drag.item.releasePointerCapture(drag.pointer);
    unmark();
    drag = null;
    doc.removeEventListener('keydown', onEscape, true);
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

  nav.addEventListener('pointerdown', event => {
    if (drag) return;
    // A drag whose click never came (released outside) must not swallow this one.
    swallowClick = false;
    if (!event.isPrimary || event.button !== 0) return;
    const button = (event.target as Element | null)?.closest?.(`${ITEM} > button:first-child`);
    const item = button?.parentElement;
    if (!item || !nav.contains(item)) return;
    drag = {
      pointer: event.pointerId,
      item,
      x: event.clientX,
      y: event.clientY,
      on: false,
      before: null,
    };
    doc.addEventListener('keydown', onEscape, true);
  });

  nav.addEventListener('pointermove', event => {
    if (!drag || event.pointerId !== drag.pointer) return;
    if (!drag.item.isConnected) {
      // The bar was rebuilt under the drag (Neovim sent new lists).
      end();
      return;
    }
    if (!drag.on) {
      if (Math.hypot(event.clientX - drag.x, event.clientY - drag.y) < DRAG_SLOP) return;
      drag.on = true;
      try {
        drag.item.setPointerCapture?.(drag.pointer);
      } catch {
        // A pointer that is no longer active: the drag goes on without capture.
      }
      drag.item.classList.add(DRAGGING_CLASS);
    }
    event.preventDefault();
    const before = dropBefore(drag.item, event.clientX);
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
