// src/client/render/copyDoc.ts
//
// What "Copy as rich text" / "Copy as plain text" puts on the clipboard. Built
// from the rendered page, so no second Markdown converter is needed. The page
// carries things that must not travel into another application (cursor marker,
// source-position spans, highlighter colors, still blurred private blocks,
// image URLs with the session token), so the copy works on a cleaned clone.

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
  LI: 'ul, ol',
  OL: 'li',
  UL: 'li',
  TABLE: 'tr, td, th',
  TBODY: 'tr, td, th',
  THEAD: 'tr, td, th',
  TR: 'td, th',
};

/** The selected range when it lies in `container` and covers something. */
export function selectedRange(container: HTMLElement, selection: Selection | null): Range | null {
  if (!selection || selection.rangeCount === 0 || selection.isCollapsed) return null;
  const range = selection.getRangeAt(0);
  if (!container.contains(range.commonAncestorContainer)) return null;
  return range.cloneRange();
}

function isHidden(el: Element, container: HTMLElement): boolean {
  return !el.hasAttribute('data-revealed') && !container.classList.contains('mdview-reveal-all');
}

/** A detached copy of the selection, or of the whole document without a range. */
function cloneContent(container: HTMLElement, range: Range | null): HTMLElement {
  const root = container.ownerDocument.createElement('div');
  if (!range) {
    for (const child of Array.from(container.childNodes)) root.append(child.cloneNode(true));
    return root;
  }
  let node: Node | null = range.commonAncestorContainer;
  let content: DocumentFragment = range.cloneContents();
  while (node && node !== container) {
    if (node instanceof Element) {
      // A selection inside a blurred block copies nothing of it.
      if (node.hasAttribute('data-private') && isHidden(node, container)) return root;
      const parts = NEEDS_PARTS[node.tagName];
      const holdsParts = !parts || content.querySelector(parts) !== null;
      if (KEEP_ANCESTORS.has(node.tagName) && holdsParts) {
        const wrapper = node.cloneNode(false) as Element;
        // A numbered list keeps the number of the first selected item.
        if (node.tagName === 'OL') {
          const first = Array.from(node.children).findIndex(li => range.intersectsNode(li));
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
  root.querySelectorAll('[data-private]').forEach(el => {
    if (isHidden(el, container)) el.remove();
  });
  // Highlighters rebuild code as colored spans; the colors belong to the theme.
  root.querySelectorAll('pre').forEach(pre => {
    const code = doc.createElement('code');
    code.textContent = pre.textContent;
    pre.replaceChildren(code);
  });
  root.querySelectorAll('input, textarea, select').forEach(el => {
    const field = el as HTMLInputElement;
    let value = field.value;
    if (field.type === 'checkbox' || field.type === 'radio') value = field.checked ? '☑' : '☐';
    el.replaceWith(doc.createTextNode(value));
  });
  root.querySelectorAll('img').forEach(img => {
    // Only a web or data URL still loads elsewhere.
    if (!/^(https?:|data:)/i.test(img.getAttribute('src') ?? '')) {
      img.replaceWith(doc.createTextNode(img.getAttribute('alt') ?? ''));
    }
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
  'ARTICLE BLOCKQUOTE DIV DL FIGURE H1 H2 H3 H4 H5 H6 HR P SECTION TABLE'.split(' '),
);

/** The cleaned content as text, with the line structure the page shows. */
function toPlainText(root: HTMLElement): string {
  const pres: string[] = [];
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
        if (list?.tagName === 'OL') {
          const start = Number(list.getAttribute('start') ?? 1);
          marker = `${start + Array.from(list.children).indexOf(node)}. `;
        }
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
  return walk(root, 0)
    .replace(/ *\n */g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim()
    .replaceAll(INDENT, '  ')
    .replace(new RegExp(`${PRE}(\\d+)${PRE}`, 'g'), (_, i: string) => pres[Number(i)]);
}

/** HTML and plain text for `range`, or for the whole document when it is null. */
export function buildCopyContent(container: HTMLElement, range: Range | null): CopyContent {
  const root = cloneContent(container, range);
  clean(root, container);
  return { html: root.innerHTML.trim(), text: toPlainText(root) };
}
