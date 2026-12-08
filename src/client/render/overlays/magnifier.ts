// src/client/render/overlays/magnifier.ts
//
// Focus zoom: the block under the Neovim cursor is shown larger, so whoever
// watches a shared tab sees where the speaker is reading. It is a class on that
// block and a CSS transform: nothing moves around it and there is no geometry
// to go stale on a resize.

import { parseSourcePos } from '../blockEdit';
import type { Overlay, OverlayCtx } from './types';

export const MAGNIFIED_CLASS = 'mdview-magnified';

const BLOCKS = 'p, li, h1, h2, h3, h4, h5, h6, pre, table, blockquote';

/** The smallest block that holds source line `line`, or null (a blank line). */
export function blockAt(root: HTMLElement, line: number): HTMLElement | null {
  let best: HTMLElement | null = null;
  let bestSpan = Infinity;
  root.querySelectorAll<HTMLElement>('[data-sourcepos]').forEach(el => {
    if (!el.matches(BLOCKS)) return;
    const pos = parseSourcePos(el.getAttribute('data-sourcepos'));
    if (!pos || line < pos.start || line > pos.end) return;
    const span = pos.end - pos.start;
    // Later in document order means deeper when the spans are equal.
    if (span <= bestSpan) {
      best = el;
      bestSpan = span;
    }
  });
  return best;
}

let ctx: OverlayCtx | null = null;
let current: HTMLElement | null = null;
let line = 0;

function place(): void {
  const next = ctx && line > 0 ? blockAt(ctx.root, line) : null;
  if (next === current && current?.classList.contains(MAGNIFIED_CLASS)) return;
  current?.classList.remove(MAGNIFIED_CLASS);
  next?.classList.add(MAGNIFIED_CLASS);
  current = next;
}

export const magnifierOverlay: Overlay = {
  name: 'magnifier',
  mount(context) {
    ctx = context;
    place();
  },
  unmount() {
    current?.classList.remove(MAGNIFIED_CLASS);
    current = null;
    ctx = null;
    line = 0;
  },
  onCursor(cursorLine) {
    line = cursorLine;
    place();
  },
  onRender() {
    place();
  },
};
