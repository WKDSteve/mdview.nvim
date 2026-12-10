// src/client/render/copyMenu.ts
//
// The "Copy" button of the preview and the same menu on right-click: the
// selection, or the whole document, as rich text or as plain text. Shift +
// right-click keeps the browser's own menu, and so do links, images and fields.

import { buildCopyContent, selectionContent, type CopyContent } from './copyDoc';
import { selectedLines, type LineRange, type NewBufferWhere } from './newBuffer';

export type CopyFormat = 'rich' | 'plain';

/**
 * Put `content` on the clipboard. The async API needs a secure context
 * (localhost is one, a LAN address over http is not); there the copy event of
 * the older command carries the same data.
 */
export async function writeClipboard(
  content: CopyContent,
  format: CopyFormat,
  doc: Document = document,
): Promise<void> {
  const clipboard = doc.defaultView?.navigator.clipboard;
  try {
    if (format === 'plain' && clipboard?.writeText) {
      await clipboard.writeText(content.text);
      return;
    }
    if (format === 'rich' && clipboard?.write && typeof ClipboardItem !== 'undefined') {
      await clipboard.write([
        new ClipboardItem({
          'text/html': new Blob([content.html], { type: 'text/html' }),
          'text/plain': new Blob([content.text], { type: 'text/plain' }),
        }),
      ]);
      return;
    }
  } catch {
    /* refused: try the copy event below */
  }
  let written = false;
  const onCopy = (ev: ClipboardEvent): void => {
    if (!ev.clipboardData) return;
    if (format === 'rich') ev.clipboardData.setData('text/html', content.html);
    ev.clipboardData.setData('text/plain', content.text);
    ev.preventDefault();
    written = true;
  };
  // Capture and stop: the Ctrl+C handler of `installCopyMenu` must not add to it.
  const capture = (ev: ClipboardEvent): void => {
    onCopy(ev);
    ev.stopImmediatePropagation();
  };
  doc.addEventListener('copy', capture, true);
  try {
    doc.execCommand('copy');
  } finally {
    doc.removeEventListener('copy', capture, true);
  }
  if (!written) throw new Error('clipboard unavailable');
}

export interface CopyMenuOptions {
  notify: (message: string, ok: boolean) => void;
  write?: typeof writeClipboard;
  /**
   * With this, the menu also offers "Open in a new Neovim buffer" (in the
   * current window) and "Open in a new Neovim tab": it gets the source lines of
   * the selection, or null for the whole document, and where the buffer goes.
   */
  newBuffer?: (lines: LineRange | null, where: NewBufferWhere) => void;
}

const ITEMS: { format: CopyFormat; label: string }[] = [
  { format: 'rich', label: 'Copy as rich text' },
  { format: 'plain', label: 'Copy as plain text' },
];

/** Add the button and the menu for `container`. */
export function installCopyMenu(container: HTMLElement, options: CopyMenuOptions): void {
  const doc = container.ownerDocument;
  const write = options.write ?? writeClipboard;
  // The selection, built when the menu opens: moving the focus may drop it, and
  // a re-render while the menu is open collapses its range.
  let selected: CopyContent | null = null;
  let selectedRange: LineRange | null = null;

  const button = doc.createElement('button');
  button.type = 'button';
  button.className = 'mdview-copy-button';
  button.textContent = 'Copy';
  button.title = 'Copy the selection or the whole document';
  button.setAttribute('aria-haspopup', 'menu');
  button.setAttribute('aria-expanded', 'false');

  const menu = doc.createElement('div');
  menu.className = 'mdview-copy-menu';
  menu.setAttribute('role', 'menu');
  menu.setAttribute('aria-label', 'Copy');
  menu.hidden = true;

  const close = (): void => {
    if (menu.hidden) return;
    const hadFocus = menu.contains(doc.activeElement);
    menu.hidden = true;
    button.setAttribute('aria-expanded', 'false');
    if (hadFocus) button.focus({ preventScroll: true });
  };

  const open = (x?: number, y?: number): void => {
    selected = selectionContent(container, doc.getSelection());
    selectedRange = options.newBuffer ? selectedLines(container, doc.getSelection()) : null;
    menu.hidden = false;
    button.setAttribute('aria-expanded', 'true');
    menu.classList.toggle('mdview-copy-menu-at-pointer', x !== undefined);
    if (x !== undefined && y !== undefined) {
      const view = doc.defaultView;
      const maxX = (view?.innerWidth ?? 0) - menu.offsetWidth - 4;
      const maxY = (view?.innerHeight ?? 0) - menu.offsetHeight - 4;
      menu.style.left = `${Math.max(4, Math.min(x, maxX))}px`;
      menu.style.top = `${Math.max(4, Math.min(y, maxY))}px`;
    } else {
      menu.style.removeProperty('left');
      menu.style.removeProperty('top');
    }
    menu.querySelector('button')?.focus({ preventScroll: true });
  };

  for (const { format, label } of ITEMS) {
    const item = doc.createElement('button');
    item.type = 'button';
    item.setAttribute('role', 'menuitem');
    item.dataset.format = format;
    item.textContent = label;
    item.addEventListener('click', () => {
      const what = selected ? 'Selection' : 'Document';
      const content = selected ?? buildCopyContent(container, null);
      close();
      if (!content.text) {
        options.notify('Nothing to copy', false);
        return;
      }
      write(content, format, doc).then(
        () =>
          options.notify(`${what} copied as ${format === 'rich' ? 'rich' : 'plain'} text`, true),
        () => options.notify('Copy failed: the browser refused the clipboard', false),
      );
    });
    menu.append(item);
  }

  if (options.newBuffer) {
    const newBuffer = options.newBuffer;
    const NEW_ITEMS: { where: NewBufferWhere; action: string; label: string; title: string }[] = [
      {
        where: 'window',
        action: 'new-buffer',
        label: 'Open in a new Neovim buffer',
        title:
          'The Markdown of the selection, or of the whole document, in a new buffer in the current Neovim window',
      },
      {
        where: 'tab',
        action: 'new-tab',
        label: 'Open in a new Neovim tab',
        title:
          'The Markdown of the selection, or of the whole document, in a new buffer in a Neovim tab of its own',
      },
    ];
    for (const { where, action, label, title } of NEW_ITEMS) {
      const item = doc.createElement('button');
      item.type = 'button';
      item.setAttribute('role', 'menuitem');
      item.dataset.action = action;
      item.textContent = label;
      item.title = title;
      item.addEventListener('click', () => {
        // Lines of the selection; none selected: the whole document.
        const lines = selectedRange;
        close();
        if (!lines && selected) {
          options.notify('No new buffer: the selection has no source lines', false);
          return;
        }
        newBuffer(lines, where);
      });
      menu.append(item);
    }
  }

  // Ctrl+C, the browser's own "Copy" and dragging a selection out of the page get
  // the same cleaned content: no blurred block, no image URL with the token.
  const hand = (data: DataTransfer): boolean => {
    const content = selectionContent(container, doc.getSelection());
    if (!content) return false;
    data.setData('text/html', content.html);
    data.setData('text/plain', content.text);
    return true;
  };
  doc.addEventListener('copy', ev => {
    // A text field copies its own text; a focused checkbox has none.
    if (doc.activeElement?.matches('textarea, input:not([type=checkbox], [type=radio])')) return;
    if (ev.clipboardData && hand(ev.clipboardData)) ev.preventDefault();
  });
  container.addEventListener('dragstart', ev => {
    if (!ev.dataTransfer || doc.getSelection()?.isCollapsed !== false) return;
    ev.dataTransfer.clearData();
    hand(ev.dataTransfer);
  });

  // A press must not collapse the selection that is about to be copied.
  for (const el of [button, menu]) {
    el.addEventListener('mousedown', ev => ev.preventDefault());
  }
  button.addEventListener('click', () => (menu.hidden ? open() : close()));

  container.addEventListener('contextmenu', ev => {
    const target = ev.target as Element | null;
    if (ev.shiftKey || target?.closest?.('a, img, input, textarea, select')) return;
    ev.preventDefault();
    open(ev.clientX, ev.clientY);
  });

  doc.addEventListener('pointerdown', ev => {
    const target = ev.target as Node;
    if (!menu.contains(target) && target !== button) close();
  });
  doc.addEventListener('keydown', ev => {
    if (menu.hidden) return;
    if (ev.key === 'Escape' || ev.key === 'Tab') {
      if (ev.key === 'Escape') ev.preventDefault();
      close();
      return;
    }
    if (ev.key !== 'ArrowDown' && ev.key !== 'ArrowUp') return;
    ev.preventDefault();
    const items = Array.from(menu.querySelectorAll('button'));
    const at = items.indexOf(doc.activeElement as HTMLButtonElement);
    const step = ev.key === 'ArrowDown' ? 1 : -1;
    items[(at + step + items.length) % items.length].focus();
  });
  container.addEventListener('scroll', close, { passive: true });

  doc.body.append(button, menu);
}
