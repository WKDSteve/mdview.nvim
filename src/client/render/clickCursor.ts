// src/client/render/clickCursor.ts
//
// A click on the text of the preview puts the Neovim cursor there
// (browser.click_sets_cursor, `:MDView clickcursor`). The reverse of
// sourcePos.ts: a DOM position back to a source line and byte column.

/** A source position as Neovim counts it: line 1-based, byte column 0-based. */
export interface SourcePoint {
  line: number;
  col: number;
}

/** Clicks on these keep their own meaning. */
const OWN_CLICK =
  'a, button, input, textarea, select, label, summary, dialog, [data-private], [contenteditable="true"]';

/** A press that moved further than this (px) was a drag, not a click. */
const DRAG_PX = 4;

const utf8 = new TextEncoder();

function textBefore(el: Node, node: Node, offset: number): string {
  const range = el.ownerDocument!.createRange();
  range.selectNodeContents(el);
  range.setEnd(node, offset);
  return range.toString();
}

function startLine(el: Element): number {
  return Number((el.getAttribute('data-sourcepos') ?? '').split(':')[0]);
}

/**
 * The source position of the DOM position (`node`, `offset`) under `container`:
 * exact in text the renderer mapped (`data-sp`), in code blocks and in the
 * source view; else the first line of the surrounding block. Null where the
 * page knows no source line.
 */
export function sourcePointAt(
  container: HTMLElement,
  node: Node,
  offset: number,
): SourcePoint | null {
  const el = node.nodeType === 1 ? (node as Element) : node.parentElement;
  if (!el || !container.contains(el)) return null;

  const run = el.closest('span[data-sp]');
  if (run) {
    const [line, col] = (run.getAttribute('data-sp') ?? '').split(':').map(Number);
    if (line > 0 && col > 0) {
      return { line, col: col - 1 + utf8.encode(textBefore(run, node, offset)).length };
    }
  }

  // The source view: one element per line.
  const row = el.closest<HTMLElement>('[data-line]');
  if (row) {
    const line = Number(row.dataset.line);
    if (line > 0) return { line, col: utf8.encode(textBefore(row, node, offset)).length };
  }

  const block = el.closest('[data-sourcepos]');
  if (!block || !container.contains(block)) return null;
  const first = startLine(block);
  if (!(first > 0)) return null;

  if (block.tagName === 'PRE') {
    const lines = (block.textContent ?? '').replace(/\n$/, '').split('\n').length;
    const end = Number((block.getAttribute('data-sourcepos') ?? '').split('-')[1]?.split(':')[0]);
    // A fenced block spans its delimiters, an indented one does not.
    const fence = end - first + 1 === lines ? 0 : 1;
    const before = textBefore(block, node, offset).split('\n');
    return {
      line: first + fence + before.length - 1,
      col: utf8.encode(before[before.length - 1]).length,
    };
  }
  return { line: first, col: 0 };
}

/** The DOM position under the pointer, where the browser can say. */
function caretAt(doc: Document, x: number, y: number): { node: Node; offset: number } | null {
  if (typeof doc.caretPositionFromPoint === 'function') {
    const pos = doc.caretPositionFromPoint(x, y);
    return pos ? { node: pos.offsetNode, offset: pos.offset } : null;
  }
  // Older engines; the standard call above is not everywhere yet.
  if (typeof doc.caretRangeFromPoint === 'function') {
    const range = doc.caretRangeFromPoint(x, y);
    return range ? { node: range.startContainer, offset: range.startOffset } : null;
  }
  return null;
}

export interface ClickCursorOptions {
  /** False while switched off, or while a click means something else (editing). */
  isEnabled: () => boolean;
  send: (point: SourcePoint) => void;
  /** Test seam: where the pointer is in the text. */
  caretAt?: (x: number, y: number) => { node: Node; offset: number } | null;
}

export function installClickCursor(container: HTMLElement, options: ClickCursorOptions): void {
  const locate =
    options.caretAt ?? ((x: number, y: number) => caretAt(container.ownerDocument, x, y));
  let down: { x: number; y: number } | null = null;

  container.addEventListener('mousedown', ev => {
    down = { x: ev.clientX, y: ev.clientY };
  });
  container.addEventListener('click', (ev: MouseEvent) => {
    if (!options.isEnabled() || ev.defaultPrevented || ev.button !== 0) return;
    if (ev.ctrlKey || ev.metaKey || ev.shiftKey || ev.altKey) return;
    const target = ev.target as Element | null;
    if (!target || target.closest(OWN_CLICK)) return;
    // Selecting text with the mouse stays selecting text.
    if (down && Math.hypot(ev.clientX - down.x, ev.clientY - down.y) > DRAG_PX) return;
    const selection = container.ownerDocument.getSelection();
    if (selection && !selection.isCollapsed) return;

    const caret = locate(ev.clientX, ev.clientY);
    // The caret the browser reports can be next to the clicked element (an
    // image, empty space): then that element's own block decides.
    const point =
      (caret && target.contains(caret.node)
        ? sourcePointAt(container, caret.node, caret.offset)
        : null) ?? sourcePointAt(container, target, 0);
    if (point) options.send(point);
  });
}
