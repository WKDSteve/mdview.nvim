// src/client/render/tabBar.ts
//
// The bar of Neovim tabs at the top of the preview (browser.tab_bar,
// :MDView tabbar). Neovim sends the list of its tabpages as the `tabs` field of
// a control message; a click asks Neovim to switch, through the /nav bridge, as
// "mdview-tab:<handle>". The bar never marks a tab current by itself: it shows
// what Neovim reports, so a switch Neovim refused leaves it where it was.
//
// It is navigation, not an ARIA tablist (there are no tab panels): a <nav>
// with plain buttons in the Tab order, the current one with aria-current. One
// row that scrolls sideways when the tabs do not fit.

export interface TabEntry {
  /** Neovim's tabpage handle: what a click sends back. */
  id: number;
  /** The tab number as `:tabnext` counts it. */
  nr: number;
  name: string;
  /** The tab shows something the preview can show. */
  md: boolean;
  current: boolean;
}

export const TAB_HREF_PREFIX = 'mdview-tab:';
export const TAB_REFRESH_HREF = `${TAB_HREF_PREFIX}refresh`;
export const MAX_TABS = 100;
export const MAX_TAB_NAME = 120;

const ID = 'mdview-tabbar';
const ON_CLASS = 'mdview-tabbar-on';

function isPositiveInt(v: unknown): v is number {
  return typeof v === 'number' && Number.isInteger(v) && v > 0;
}

/**
 * The `tabs` field of a control message: a list of entries (broken ones
 * skipped, at most MAX_TABS), `false` to remove the bar, or undefined when the
 * field is missing or of the wrong type.
 */
export function parseTabs(raw: unknown): TabEntry[] | false | undefined {
  if (raw === false) return false;
  if (!Array.isArray(raw)) return undefined;
  const out: TabEntry[] = [];
  for (const item of raw) {
    if (out.length >= MAX_TABS) break;
    if (typeof item !== 'object' || item === null) continue;
    const { id, nr, name, md, current } = item as Record<string, unknown>;
    if (!isPositiveInt(id) || !isPositiveInt(nr) || typeof name !== 'string') continue;
    out.push({
      id,
      nr,
      name: name.slice(0, MAX_TAB_NAME),
      md: md === true,
      current: current === true,
    });
  }
  return out;
}

/** The href a click on the tab with Neovim handle `id` sends to /nav. */
export function tabHref(id: number): string {
  return `${TAB_HREF_PREFIX}${id}`;
}

function bar(doc: Document, onPick: (id: number) => void): HTMLElement {
  const existing = doc.getElementById(ID);
  if (existing) return existing;
  const nav = doc.createElement('nav');
  nav.id = ID;
  nav.className = 'mdview-tabbar';
  nav.setAttribute('aria-label', 'Neovim tabs');
  nav.addEventListener('click', event => {
    const button = (event.target as Element | null)?.closest?.('button[data-tab]');
    if (!button || !nav.contains(button)) return;
    const id = Number(button.getAttribute('data-tab'));
    if (button.getAttribute('aria-current') === 'true' || !isPositiveInt(id)) return;
    onPick(id);
  });
  doc.body.prepend(nav);
  return nav;
}

/**
 * Show `tabs` (or, for `false` or an empty list, remove the bar). `onPick` gets
 * the handle of a clicked tab that is not the current one.
 */
export function applyTabs(
  tabs: TabEntry[] | false,
  onPick: (id: number) => void,
  doc: Document = document,
): void {
  if (tabs === false || tabs.length === 0) {
    doc.getElementById(ID)?.remove();
    doc.body.classList.remove(ON_CLASS);
    return;
  }
  const nav = bar(doc, onPick);
  const hadFocus = nav.contains(doc.activeElement);
  const focusedId = hadFocus ? doc.activeElement?.getAttribute('data-tab') : null;

  const buttons = tabs.map(tab => {
    const button = doc.createElement('button');
    button.type = 'button';
    button.dataset.tab = String(tab.id);
    button.title = tab.md ? tab.name : `${tab.name} (not shown in the preview)`;
    if (!tab.md) button.classList.add('mdview-tab-other');
    if (tab.current) button.setAttribute('aria-current', 'true');
    const nr = doc.createElement('span');
    nr.className = 'mdview-tab-nr';
    nr.textContent = String(tab.nr);
    const name = doc.createElement('span');
    name.className = 'mdview-tab-name';
    name.textContent = tab.name;
    button.append(nr, ' ', name);
    return button;
  });
  nav.replaceChildren(...buttons);
  doc.body.classList.add(ON_CLASS);

  // Keyboard users keep their place across the rebuild a switch causes.
  if (focusedId) {
    buttons.find(b => b.dataset.tab === focusedId)?.focus({ preventScroll: true });
  }
  const current = nav.querySelector('button[aria-current="true"]');
  // Only the bar scrolls: #mdview-root is the page's scroll viewport, the
  // body does not scroll.
  current?.scrollIntoView?.({ block: 'nearest', inline: 'nearest' });
}
