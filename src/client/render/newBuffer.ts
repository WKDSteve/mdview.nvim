// src/client/render/newBuffer.ts
//
// "Open in a new Neovim buffer" / "Open in a new Neovim tab" in the Copy menu:
// Neovim copies the source lines of the selection (or the whole document) into
// a new buffer and shows it in the current window, or in a tab of its own
// (lua/mdview/core/new_buffer.lua). The request goes through the /nav bridge as
// "mdview-newbuf:<first>:<last>:<doc>" or "mdview-newtab:...", 0:0 for the
// whole document; Neovim takes the lines from the buffer, so the new buffer
// holds Markdown, not the rendered text.

export const NEW_BUFFER_HREF_PREFIX = 'mdview-newbuf:';
export const NEW_TAB_HREF_PREFIX = 'mdview-newtab:';

/** Where Neovim shows the new buffer: the current window, or a tab of its own. */
export type NewBufferWhere = 'window' | 'tab';

export interface LineRange {
  first: number;
  last: number;
}

const POSITIONED = '[data-sourcepos], span[data-sp]';

/** The source lines an element covers: `data-sp` "sl:sc:el:ec" or `data-sourcepos` "sl:sc-el:ec". */
function linesOf(el: Element): LineRange | null {
  const sp = el.getAttribute('data-sp');
  if (sp) {
    const [sl, , el2] = sp.split(':').map(Number);
    return valid(sl, el2);
  }
  const pos = el.getAttribute('data-sourcepos');
  const m = pos?.match(/^(\d+):\d+-(\d+):\d+$/);
  return m ? valid(Number(m[1]), Number(m[2])) : null;
}

function valid(first: number, last: number): LineRange | null {
  if (!Number.isInteger(first) || !Number.isInteger(last) || first < 1 || last < first) return null;
  return { first, last };
}

/**
 * The source lines the selection touches in `container`, or null when nothing
 * of it is selected. Only the innermost positioned elements count: a list
 * around the selected item would otherwise widen it to the whole list. Lines
 * are whole: a selection inside a paragraph takes the lines of the runs it
 * touches.
 */
export function selectedLines(
  container: HTMLElement,
  selection: Selection | null,
): LineRange | null {
  if (!selection || selection.isCollapsed) return null;
  let first = Infinity;
  let last = -Infinity;
  for (let i = 0; i < selection.rangeCount; i++) {
    const range = selection.getRangeAt(i).cloneRange();
    if (!range.intersectsNode(container)) continue;
    // A triple click ends at offset 0 of the next block: that block is not selected.
    while (range.endOffset === 0 && range.endContainer !== container && !range.collapsed) {
      range.setEndBefore(range.endContainer);
    }
    const hit = Array.from(container.querySelectorAll(POSITIONED)).filter(el =>
      range.intersectsNode(el),
    );
    hit.forEach((el, k) => {
      // Document order: a descendant comes right after its ancestor.
      const next = hit[k + 1];
      if (next && el.contains(next)) return;
      const lines = linesOf(el);
      if (!lines) return;
      first = Math.min(first, lines.first);
      last = Math.max(last, lines.last);
    });
  }
  return Number.isFinite(first) && Number.isFinite(last) ? { first, last } : null;
}

/** The href asking Neovim for a new buffer of `lines` (null: the whole document) of `doc`. */
export function newBufferHref(
  lines: LineRange | null,
  doc: string | null,
  where: NewBufferWhere = 'window',
): string {
  const range = lines ? `${lines.first}:${lines.last}` : '0:0';
  const prefix = where === 'tab' ? NEW_TAB_HREF_PREFIX : NEW_BUFFER_HREF_PREFIX;
  return `${prefix}${range}:${doc ?? ''}`;
}
