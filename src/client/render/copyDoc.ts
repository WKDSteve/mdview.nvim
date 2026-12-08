// src/client/render/copyDoc.ts
//
// What "Copy as rich text" / "Copy as plain text" puts on the clipboard. Built
// from the rendered page, so no second Markdown converter is needed. The page
// carries things that must not travel into another application (cursor marker,
// source-position spans, highlighter colors, still blurred private blocks,
// image URLs with the session token), so the copy works on a cleaned clone.

import { PARKED_ATTR } from './images';
import { SOURCE_CLASS, sourceCopyContent } from './sourceView';

export interface CopyContent {
  html: string;
  text: string;
}

/** Elements the preview itself inserts into the document. */
const PAGE_ONLY = [
  '.mdview-blank-spacer',
  '.mdview-block-editor',
  '.mdview-selection-layer',
  '.mdview-cursor-bar',
  '.mdview-cursor-caret',
  '.mdview-cursor-block',
  '.mdview-img-button',
  '.mdview-img-label',
  '.mdview-img-error',
  'script',
  'style',
].join(',');

/** Ancestors a partial selection needs so it keeps its shape (list, table, code, link ...). */
const KEEP_ANCESTORS = new Set(
  'A B BLOCKQUOTE CODE DEL EM H1 H2 H3 H4 H5 H6 I LI OL PRE S STRONG TABLE TBODY THEAD TR UL'.split(
    ' ',
  ),
);

/**
 * List and table ancestors only wrap a selection that holds whole parts of
 * them: a few words out of one item are text, not a one-item list.
 */
const NEEDS_PARTS: Record<string, string> = {
  TABLE: 'tr, td, th',
  TBODY: 'tr, td, th',
  THEAD: 'tr, td, th',
  TR: 'td, th',
};

/** `range` cut to `container`, or null when it does not touch it. */
function clip(container: HTMLElement, original: Range): Range | null {
  const range = original.cloneRange();
  if (container.contains(range.commonAncestorContainer)) return range;
  if (!range.intersectsNode(container)) return null;
  if (!container.contains(range.startContainer)) range.setStart(container, 0);
  if (!container.contains(range.endContainer)) {
    range.setEnd(container, container.childNodes.length);
  }
  return range;
}

/**
 * The selected parts of `container` as clipboard content, or null when nothing
 * of it is selected. A selection reaching beyond it (select all) is cut to the
 * document; Firefox can hold several ranges at once.
 */
export function selectionContent(
  container: HTMLElement,
  selection: Selection | null,
): CopyContent | null {
  if (!selection || selection.isCollapsed) return null;
  const parts: CopyContent[] = [];
  for (let i = 0; i < selection.rangeCount; i++) {
    const range = clip(container, selection.getRangeAt(i));
    if (range) parts.push(buildCopyContent(container, range));
  }
  if (parts.length === 0) return null;
  return {
    html: parts.map(p => p.html).join('\n'),
    text: parts.map(p => p.text).join('\n'),
  };
}

function isHidden(el: Element, container: HTMLElement): boolean {
  return !el.hasAttribute('data-revealed') && !container.classList.contains('mdview-reveal-all');
}

/**
 * A triple click ends at offset 0 of the next block, whose empty shell would be
 * copied too (an extra list marker). Pull the end back before such blocks.
 */
function withoutEmptyTail(container: HTMLElement, range: Range): Range {
  const trimmed = range.cloneRange();
  while (trimmed.endOffset === 0 && trimmed.endContainer !== container && !trimmed.collapsed) {
    trimmed.setEndBefore(trimmed.endContainer);
  }
  return trimmed;
}

/** Whether the fragment holds what `tag` needs to be worth wrapping around it. */
function holdsParts(content: DocumentFragment, tag: string): boolean {
  const top = Array.from(content.children);
  // A list wraps items, not another list.
  if (tag === 'UL' || tag === 'OL') return top.some(el => el.tagName === 'LI');
  // An item wraps a nested list only next to text of its own.
  if (tag === 'LI') {
    return (
      content.querySelector('ul, ol') !== null &&
      Array.from(content.childNodes).some(
        n => !/^(UL|OL)$/.test(n.nodeName) && (n.textContent ?? '').trim() !== '',
      )
    );
  }
  const parts = NEEDS_PARTS[tag];
  return !parts || content.querySelector(parts) !== null;
}

/** A detached copy of the selection, or of the whole document without a range. */
function cloneContent(container: HTMLElement, range: Range | null): HTMLElement {
  const root = container.ownerDocument.createElement('div');
  if (!range) {
    for (const child of Array.from(container.childNodes)) root.append(child.cloneNode(true));
    return root;
  }
  const selected = withoutEmptyTail(container, range);
  let node: Node | null = selected.commonAncestorContainer;
  let content: DocumentFragment = selected.cloneContents();
  while (node && node !== container) {
    if (node instanceof Element) {
      // A selection inside a blurred block copies nothing of it.
      if (node.hasAttribute('data-private') && isHidden(node, container)) return root;
      const partOfLink = node.tagName === 'A' && content.textContent !== node.textContent;
      if (KEEP_ANCESTORS.has(node.tagName) && !partOfLink && holdsParts(content, node.tagName)) {
        const wrapper = node.cloneNode(false) as Element;
        // A numbered list keeps the number of the first selected item.
        if (node.tagName === 'OL') {
          const first = Array.from(node.children).findIndex(li => selected.intersectsNode(li));
          const start = Number(node.getAttribute('start') ?? 1) + Math.max(0, first);
          if (start !== 1) wrapper.setAttribute('start', String(start));
        }
        wrapper.append(content);
        content = container.ownerDocument.createDocumentFragment();
        content.append(wrapper);
      }
    }
    node = node.parentNode;
  }
  root.append(content);
  return root;
}

function unwrap(el: Element): void {
  el.replaceWith(...Array.from(el.childNodes));
}

function clean(root: HTMLElement, container: HTMLElement): void {
  const doc = container.ownerDocument;
  root.querySelectorAll(PAGE_ONLY).forEach(el => el.remove());
  // A diagram is copied as the block it was drawn from.
  root.querySelectorAll('pre[data-mermaid-source]').forEach(pre => {
    const code = doc.createElement('code');
    code.className = 'language-mermaid';
    code.textContent = pre.getAttribute('data-mermaid-source');
    pre.replaceChildren(code);
  });

  root.querySelectorAll('[data-private]').forEach(el => {
    if (isHidden(el, container)) el.remove();
  });
  // A folded block shows its summary only.
  root.querySelectorAll('details:not([open])').forEach(details => {
    details.replaceChildren(...Array.from(details.children).filter(c => c.tagName === 'SUMMARY'));
  });
  // Highlighters rebuild code as colored spans; the colors belong to the theme.
  root.querySelectorAll('pre').forEach(pre => {
    const code = doc.createElement('code');
    code.textContent = pre.textContent;
    pre.replaceChildren(code);
  });
  root.querySelectorAll('input, textarea, select').forEach(el => {
    const field = el as HTMLInputElement;
    // What the page does not show does not travel.
    if (field.type === 'hidden' || field.type === 'password') {
      el.remove();
      return;
    }
    let value = field.value;
    if (field.type === 'checkbox' || field.type === 'radio') value = field.checked ? '☑' : '☐';
    el.replaceWith(doc.createTextNode(value));
  });
  root.querySelectorAll('img').forEach(img => {
    // A picture the page holds back (collapsed, off) is copied like a shown one.
    const parked = img.getAttribute(PARKED_ATTR);
    if (parked !== null) img.setAttribute('src', parked);
    img.removeAttribute('hidden');
    // Only a web or data URL still loads elsewhere.
    if (!/^(https?:|data:)/i.test(img.getAttribute('src') ?? '')) {
      img.replaceWith(doc.createTextNode(img.getAttribute('alt') ?? ''));
    }
  });
  // Footnotes: the reference reads "[1]", not a digit glued to the word before
  // it, and the way back to it is dropped.
  root.querySelectorAll('a[href^="#fnref"]').forEach(a => a.remove());
  root.querySelectorAll('sup > a[href^="#fn"]').forEach(a => {
    a.replaceWith(doc.createTextNode(`[${a.textContent}]`));
  });
  root.querySelectorAll('a').forEach(a => {
    // Anchors and relative links lead nowhere outside the preview.
    if (!/^(https?|mailto):/i.test(a.getAttribute('href') ?? '')) unwrap(a);
  });
  root.querySelectorAll('span, mark.spotlight').forEach(unwrap);
  root.querySelectorAll('*').forEach(el => {
    for (const name of el.getAttributeNames()) {
      if (/^(class|id|style|tabindex|data-.*)$/.test(name)) {
        el.removeAttribute(name);
      }
    }
  });
  // A table without borders pastes as loose columns.
  root.querySelectorAll('table').forEach(table => {
    table.setAttribute('border', '1');
    table.setAttribute('style', 'border-collapse:collapse');
  });
  root.normalize();
}

// Markers that survive the whitespace cleanup of `toPlainText`.
const INDENT = '\u0001';
const PRE = '\u0002';

const BLOCKS = new Set(
  'ARTICLE BLOCKQUOTE DETAILS DIV DL FIGURE H1 H2 H3 H4 H5 H6 HR P SECTION SUMMARY TABLE'.split(
    ' ',
  ),
);

/** The cleaned content as text, with the line structure the page shows. */
function toPlainText(root: HTMLElement): string {
  const pres: string[] = [];
  // Item numbers, counted once per list (searching each time is quadratic).
  const numbers = new Map<Element, number>();
  const numberOf = (list: Element, item: Element): number => {
    if (!numbers.has(item)) {
      const start = Number(list.getAttribute('start') ?? 1);
      Array.from(list.children).forEach((li, i) => numbers.set(li, start + i));
    }
    return numbers.get(item) as number;
  };
  const walk = (node: Node, depth: number): string => {
    if (node.nodeType === 3) return (node.textContent ?? '').replace(/\s+/g, ' ');
    if (!(node instanceof Element)) return '';
    const inner = (d = depth): string =>
      Array.from(node.childNodes)
        .map(child => walk(child, d))
        .join('');
    switch (node.tagName) {
      case 'BR':
        return '\n';
      case 'PRE':
        pres.push((node.textContent ?? '').replace(/\n$/, ''));
        return `\n\n${PRE}${pres.length - 1}${PRE}\n\n`;
      case 'CODE':
        pres.push(node.textContent ?? '');
        return `${PRE}${pres.length - 1}${PRE}`;
      case 'A': {
        const label = inner();
        const href = node.getAttribute('href') ?? '';
        const bare = href.replace(/^mailto:/i, '');
        return label.trim() === href || label.trim() === bare ? label : `${label} (${bare})`;
      }
      case 'UL':
      case 'OL':
        return depth > 0 ? `\n${inner()}` : `\n\n${inner()}\n\n`;
      case 'LI': {
        const list = node.parentElement;
        let marker = '- ';
        if (list?.tagName === 'OL') marker = `${numberOf(list, node)}. `;
        // The first paragraph of an item belongs on the marker's line.
        const body = inner(depth + 1)
          .replace(/^\s+|\s+$/g, '')
          .replace(/[ \n]*\n[ \n]*/g, '\n');
        return `\n${INDENT.repeat(depth)}${marker}${body}`;
      }
      case 'TR':
        return `\n${Array.from(node.children)
          .map(cell => walk(cell, depth).trim())
          .join('\t')}`;
      default:
        return BLOCKS.has(node.tagName) ? `\n\n${inner()}\n\n` : inner();
    }
  };
  return (
    walk(root, 0)
      .replace(/ *\n */g, '\n')
      .replace(/\n{3,}/g, '\n\n')
      // Not trim(): a leading tab is an empty first table cell.
      .replace(/^[ \n]+|[ \n]+$/g, '')
      .replaceAll(INDENT, '  ')
      .replace(new RegExp(`${PRE}(\\d+)${PRE}`, 'g'), (_, i: string) => pres[Number(i)])
  );
}

/** HTML and plain text for `range`, or for the whole document when it is null. */
export function buildCopyContent(container: HTMLElement, range: Range | null): CopyContent {
  // The source view is copied as the text it shows, not as markup to clean up.
  if (container.classList.contains(SOURCE_CLASS)) return sourceCopyContent(container, range);
  const root = cloneContent(container, range);
  clean(root, container);
  return { html: root.innerHTML.trim(), text: toPlainText(root) };
}
