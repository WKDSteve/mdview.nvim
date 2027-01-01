// src/client/render/barMenu.ts
//
// The right-click menu (also the Menu key and Shift+F10) of a buffer in the
// buffer and group bars and of a file in the file dialog. An entry is a /nav
// href: "mdview-tab:do:<action>:<buf>:<tab>[:<name>]" for a buffer,
// "mdview-tab:do:<action>:file:<path>" for a file (core/bar_actions); moving
// and opening use the hrefs of the bars and of the dialog. Shift + right-click
// keeps the browser's own menu.
//
// A popover (light dismiss, top layer) positioned with script: anchor
// positioning is not in every browser this page supports.

import { moveHref } from './barReorder';
import { openHref, type OpenWhere } from './filePicker';
import { closeHref, TAB_HREF_PREFIX } from './tabBar';

export interface MenuEntry {
  label: string;
  /** The href it sends; a function asks first and may send nothing. */
  href: string | (() => string | undefined);
}

const MENU_ID = 'mdview-bar-menu';
const ITEM = '.mdview-bufitem';
const FILE = 'button[data-path]';

export function doHref(action: string, buf: number, tab = 0): string {
  return `${TAB_HREF_PREFIX}do:${action}:${buf}:${tab}`;
}

export function fileDoHref(action: string, path: string): string {
  return `${TAB_HREF_PREFIX}do:${action}:file:${encodeURIComponent(path)}`;
}

/** The entries for the buffer `item` of a bar; empty when it is not one. */
export function bufferEntries(
  item: HTMLElement,
  ask: (message: string, value: string) => string | null,
): MenuEntry[] {
  const buf = Number(item.dataset.buf);
  if (!Number.isInteger(buf) || buf <= 0) return [];
  const tab = Number(item.closest<HTMLElement>('[data-tab]')?.dataset.tab ?? 0) || 0;
  const name = item.querySelector('.mdview-tab-name')?.textContent ?? '';
  const row = Array.from(item.parentElement?.children ?? [])
    .filter((el): el is HTMLElement => el.matches(ITEM))
    .map(el => Number(el.dataset.buf));
  const at = row.indexOf(buf);
  const move = (before: number): string => moveHref(buf, before, tab || undefined);
  const entries: MenuEntry[] = [
    { label: 'Copy absolute path', href: doHref('copy-abs', buf, tab) },
    { label: 'Copy relative path', href: doHref('copy-rel', buf, tab) },
    { label: 'Copy file name', href: doHref('copy-name', buf, tab) },
    { label: 'Save', href: doHref('save', buf, tab) },
    {
      label: 'Rename file…',
      href: () => {
        const next = ask('New file name', name)?.trim();
        if (!next || next === name) return undefined;
        return `${doHref('rename', buf, tab)}:${encodeURIComponent(next)}`;
      },
    },
    { label: 'Close', href: closeHref(buf) },
  ];
  if (row.length > 1) {
    entries.push({ label: 'Close others', href: doHref('close-others', buf, tab) });
  }
  if (at > 0) entries.push({ label: 'Close to the left', href: doHref('close-left', buf, tab) });
  if (at >= 0 && at < row.length - 1) {
    entries.push({ label: 'Close to the right', href: doHref('close-right', buf, tab) });
  }
  if (row.length > 1) entries.push({ label: 'Close saved', href: doHref('close-saved', buf, tab) });
  if (at > 0) {
    entries.push({ label: 'Move left', href: move(row[at - 1]) });
    entries.push({ label: 'Move to start', href: move(row[0]) });
  }
  if (at >= 0 && at < row.length - 1) {
    entries.push({ label: 'Move right', href: move(row[at + 2] ?? 0) });
    entries.push({ label: 'Move to end', href: move(0) });
  }
  if (row.length > 1) entries.push({ label: 'Sort by name', href: doHref('sort-name', buf, tab) });
  return entries;
}

/** The entries for a file of the file dialog. */
export function fileEntries(path: string): MenuEntry[] {
  if (!path) return [];
  const open = (label: string, where?: OpenWhere, background = false): MenuEntry => ({
    label,
    href: openHref(path, where, background),
  });
  return [
    open('Open'),
    open('Open in new tab', 'tab'),
    open('Open in split', 'split'),
    open('Open in the background', undefined, true),
    { label: 'Copy absolute path', href: fileDoHref('copy-abs', path) },
    { label: 'Copy relative path', href: fileDoHref('copy-rel', path) },
    { label: 'Copy file name', href: fileDoHref('copy-name', path) },
  ];
}

export interface BarMenuOptions {
  send: (href: string) => void;
  /** Entries (by label) that are left out. */
  without?: readonly string[];
  ask?: (message: string, value: string) => string | null;
  doc?: Document;
}

/** Install the menu on `doc`: one delegated listener, the bars come and go. */
export function installBarMenu(options: BarMenuOptions): () => void {
  const doc = options.doc ?? document;
  const ask = options.ask ?? ((message, value) => doc.defaultView?.prompt(message, value) ?? null);
  let opener: HTMLElement | null = null;

  const menuOf = (): HTMLElement | null => doc.getElementById(MENU_ID);

  const close = (): void => {
    const menu = menuOf();
    if (!menu) return;
    const hadFocus = menu.contains(doc.activeElement);
    menu.remove();
    if (hadFocus && opener?.isConnected) opener.focus({ preventScroll: true });
  };

  const show = (entries: MenuEntry[], host: HTMLElement, x: number, y: number): void => {
    close();
    const menu = doc.createElement('div');
    menu.id = MENU_ID;
    menu.className = 'mdview-bar-menu';
    menu.setAttribute('role', 'menu');
    menu.setAttribute('aria-label', 'Actions');
    menu.setAttribute('popover', 'manual');
    for (const entry of entries) {
      const item = doc.createElement('button');
      item.type = 'button';
      item.tabIndex = -1;
      item.setAttribute('role', 'menuitem');
      item.textContent = entry.label;
      item.addEventListener('click', event => {
        event.stopPropagation();
        close();
        const href = typeof entry.href === 'string' ? entry.href : entry.href();
        if (href) options.send(href);
      });
      menu.append(item);
    }
    // Inside the file dialog, so that its modality does not make the menu inert.
    host.append(menu);
    menu.showPopover?.();
    const view = doc.defaultView;
    const maxX = (view?.innerWidth ?? 0) - menu.offsetWidth - 4;
    const maxY = (view?.innerHeight ?? 0) - menu.offsetHeight - 4;
    menu.style.left = `${Math.max(4, Math.min(x, maxX))}px`;
    menu.style.top = `${Math.max(4, Math.min(y, maxY))}px`;
    menu.querySelector('button')?.focus({ preventScroll: true });
  };

  const onContext = (event: MouseEvent): void => {
    const target = event.target as Element | null;
    if (event.shiftKey && event.button === 2) return;
    // A held press on a touch screen drags the buffer (render/barReorder).
    if (event.defaultPrevented || !target?.closest) return;
    const item = target.closest<HTMLElement>(`#mdview-bufferbar ${ITEM}, #mdview-groupbar ${ITEM}`);
    const file = item ? null : target.closest<HTMLElement>(`.mdview-filepicker-list ${FILE}`);
    const all = item ? bufferEntries(item, ask) : file ? fileEntries(file.dataset.path ?? '') : [];
    const entries = all.filter(entry => !options.without?.includes(entry.label));
    if (!entries.length) return;
    event.preventDefault();
    const at = (item ?? file)!;
    opener = (target.closest('button') as HTMLElement | null) ?? at;
    let { clientX: x, clientY: y } = event;
    if (!x && !y) {
      // The Menu key or Shift+F10: below the entry.
      const rect = at.getBoundingClientRect();
      x = rect.left;
      y = rect.bottom;
    }
    show(entries, at.closest('dialog') ?? doc.body, x, y);
  };

  const onKey = (event: KeyboardEvent): void => {
    const menu = menuOf();
    if (!menu) return;
    const items = Array.from(menu.querySelectorAll('button'));
    const index = items.indexOf(doc.activeElement as HTMLButtonElement);
    const step: Record<string, number> = {
      ArrowDown: index + 1,
      ArrowUp: index - 1,
      Home: 0,
      End: -1,
    };
    if (event.key === 'Escape' || event.key === 'Tab') {
      // Before the dialog: Escape closes the menu only.
      event.preventDefault();
      event.stopPropagation();
      close();
    } else if (event.key in step) {
      event.preventDefault();
      event.stopPropagation();
      const next = event.key === 'ArrowUp' && index < 0 ? -1 : step[event.key];
      items[(next + items.length) % items.length]?.focus({ preventScroll: true });
    }
  };

  const onOutside = (event: Event): void => {
    const menu = menuOf();
    if (menu && !menu.contains(event.target as Node | null)) close();
  };

  doc.addEventListener('contextmenu', onContext);
  doc.addEventListener('keydown', onKey, true);
  doc.addEventListener('pointerdown', onOutside, true);
  return () => {
    close();
    doc.removeEventListener('contextmenu', onContext);
    doc.removeEventListener('keydown', onKey, true);
    doc.removeEventListener('pointerdown', onOutside, true);
  };
}
