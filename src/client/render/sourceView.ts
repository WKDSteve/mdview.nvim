// src/client/render/sourceView.ts
//
// The source view: the document as it is written, one element per source line.
// Each line carries `data-sourcepos`, so scroll sync, the cursor marker and the
// paragraph tint place themselves as they do in the rendered view. The line
// numbers are CSS content (attr), so they are never selected or copied.
//
// Private content (the line ranges the renderer reports) is wrapped in
// `[data-private]`: blurred, revealed by click or :MDView reveal, and left out
// of every copy while hidden, exactly as in the rendered view.
//
// Built with DOM APIs and textContent only: the text is untrusted.

import type { CopyContent } from './copyDoc';

export const SOURCE_CLASS = 'mdview-source-view';
export const WRAP_CLASS = 'mdview-source-wrap';
const LINE_CLASS = 'mdview-src-line';

/** A fence line with nothing but the fence (after quote and indent markers). */
const FENCE_ONLY = /^[\s>]*(`{3,}|~{3,})\s*$/;
const PRIVATE_OPENING = /(`{3,}|~{3,})\s*private\s*$/;

// What each line element showed, to copy it without reading rendered markup.
const lineText = new WeakMap<Element, string>();

/** The document split into lines; a final newline does not open another one. */
function splitLines(text: string): string[] {
  const lines = text.split('\n');
  if (lines.length > 1 && lines[lines.length - 1] === '') lines.pop();
  return lines;
}

/**
 * Which lines to hide, from the renderer's flat `[first, last]` pairs. The
 * opening and closing fence of a private block stay readable.
 */
export function hiddenLines(lines: string[], ranges: ArrayLike<number>): boolean[] {
  const hidden = lines.map(() => false);
  for (let i = 0; i + 1 < ranges.length; i += 2) {
    let first = ranges[i] - 1;
    let last = Math.min(ranges[i + 1], lines.length) - 1;
    if (first < 0 || first > last) continue;
    if (PRIVATE_OPENING.test(lines[first])) {
      first++;
      if (last >= first && FENCE_ONLY.test(lines[last])) last--;
    }
    for (let line = first; line <= last; line++) hidden[line] = true;
  }
  // The renderer knows no block inside an unused footnote or an HTML comment,
  // yet the source shows it: every private fence in the text hides its content.
  lines.forEach((text, index) => {
    const fence = PRIVATE_OPENING.exec(text.replace(/\r$/, ''));
    if (!fence) return;
    for (let line = index + 1; line < lines.length; line++) {
      const closing = FENCE_ONLY.exec(lines[line].replace(/\r$/, ''));
      if (closing && closing[1].startsWith(fence[1])) break;
      hidden[line] = true;
    }
  });
  return hidden;
}

/** Replace `container`'s content with the numbered source of `text`. */
export function renderSource(
  container: HTMLElement,
  text: string,
  privateRanges: ArrayLike<number>,
): void {
  const doc = container.ownerDocument;
  const lines = splitLines(text);
  const hidden = hiddenLines(lines, privateRanges);
  const root = doc.createDocumentFragment();
  let group: HTMLElement | null = null;
  lines.forEach((raw, index) => {
    const content = raw.replace(/\r$/, '');
    const line = doc.createElement('div');
    line.className = LINE_CLASS;
    line.dataset.line = String(index + 1);
    line.dataset.sourcepos = `${index + 1}:1-${index + 1}:${content.length}`;
    line.textContent = content;
    lineText.set(line, raw);
    if (!hidden[index]) {
      group = null;
      root.append(line);
      return;
    }
    if (!group) {
      group = doc.createElement('div');
      group.dataset.private = '';
      // The group is a block of its own for scroll sync and the cursor.
      group.dataset.sourcepos = line.dataset.sourcepos;
      root.append(group);
    }
    group.dataset.sourcepos = `${group.dataset.sourcepos?.split('-')[0]}-${index + 1}:${content.length}`;
    group.append(line);
  });
  container.style.setProperty('--mdview-line-digits', String(String(lines.length).length));
  container.replaceChildren(root);
}

function escapeHtml(text: string): string {
  return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

/** The text of `line` that `range` covers, or null when it does not touch it. */
function selectedPart(line: Element, range: Range | null): string | null {
  const full = lineText.get(line) ?? '';
  if (!range) return full;
  if (!range.intersectsNode(line)) return null;
  const node = line.firstChild;
  const covered = line.ownerDocument.createRange();
  covered.selectNodeContents(line);
  if (node && range.startContainer === node) covered.setStart(node, range.startOffset);
  else if (covered.comparePoint(range.startContainer, range.startOffset) > 0) return null;
  if (node && range.endContainer === node) covered.setEnd(node, range.endOffset);
  else if (covered.comparePoint(range.endContainer, range.endOffset) < 0) return null;
  const part = covered.toString();
  // A selection running to the end of the line keeps a CR the line does not show.
  const toEnd =
    covered.endContainer !== node || covered.endOffset === (node?.textContent ?? '').length;
  return toEnd && full.endsWith('\r') ? `${part}\r` : part;
}

/**
 * What copying from the source view yields: the Markdown itself. Lines that are
 * still blurred are left out.
 */
export function sourceCopyContent(container: HTMLElement, range: Range | null): CopyContent {
  const revealAll = container.classList.contains('mdview-reveal-all');
  const parts: string[] = [];
  container.querySelectorAll(`.${LINE_CLASS}`).forEach(line => {
    const group = line.closest('[data-private]');
    if (group && !revealAll && !group.hasAttribute('data-revealed')) return;
    const part = selectedPart(line, range);
    if (part !== null) parts.push(part);
  });
  const text = parts.join('\n');
  return { html: text ? `<pre><code>${escapeHtml(text)}</code></pre>` : '', text };
}
