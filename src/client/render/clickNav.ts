// src/client/render/clickNav.ts
//
// Click-to-navigate (experimental.click_navigate, on by default). When a user clicks a
// relative link in the preview, we don't let the browser follow it (there's no
// web server behind these paths) — instead we hand the href to Neovim via the
// relay's /nav bridge, and Neovim opens the target document, which flows back
// into the preview through the normal push path.

/**
 * Decide whether a clicked link's href should be sent to Neovim, and with what
 * value. Returns the cleaned relative path to navigate to, or null when the
 * link should be left to the browser (external URLs, in-page anchors, absolute
 * or protocol-relative paths). Fragments/queries are stripped since Neovim
 * navigates to a file, not a URL.
 */
export function navTargetFromHref(href: string | null | undefined): string | null {
  if (!href) return null;
  const h = href.trim();
  if (h === '') return null;
  if (h.startsWith('#')) return null; // in-page anchor
  if (h.startsWith('//')) return null; // protocol-relative (external)
  if (h.startsWith('/')) return null; // root-absolute — not a doc-relative link
  if (/^[a-z][a-z0-9+.-]*:/i.test(h)) return null; // has a scheme (http:, mailto:, …)

  // Normalize Windows-style backslashes to forward slashes (users on Windows
  // sometimes type `.\docs\file.md`), then drop any query/fragment.
  const clean = h.replace(/\\/g, '/').replace(/[?#].*$/, '');
  return clean === '' ? null : clean;
}

/** Where a link goes: this tab, or a preview tab of its own. */
export type LinkIntent = 'same' | 'new';

/** `browser.link_click` (?linkclick=): which of the two a plain click does. */
export type LinkClick = 'same_tab' | 'new_tab';

export function parseLinkClick(value: string | null | undefined): LinkClick {
  return value === 'new_tab' ? 'new_tab' : 'same_tab';
}

/**
 * Install delegated handlers on `root` that intercept clicks on relative links
 * and call `send(target, intent)`, preventing the browser's own navigation.
 * A Ctrl/Cmd or middle click does the other of what a plain click does
 * (`linkClick`). Shift and Alt clicks and non-navigable links are left alone.
 */
export function installClickNav(
  root: HTMLElement,
  send: (target: string, intent: LinkIntent) => void,
  linkClick: () => LinkClick = () => 'same_tab',
): void {
  const handle = (ev: MouseEvent): void => {
    if (ev.defaultPrevented || ev.shiftKey || ev.altKey) return;
    // "click" is the primary button; the middle one arrives as "auxclick".
    if (ev.button !== (ev.type === 'auxclick' ? 1 : 0)) return;
    const el = ev.target as Element | null;
    const anchor = el?.closest?.('a') as HTMLAnchorElement | null;
    if (!anchor) return;
    const target = navTargetFromHref(anchor.getAttribute('href'));
    if (target === null) return;
    ev.preventDefault();
    const modified = ev.button === 1 || ev.ctrlKey || ev.metaKey;
    send(target, modified !== (linkClick() === 'new_tab') ? 'new' : 'same');
  };
  root.addEventListener('click', handle);
  root.addEventListener('auxclick', handle);
}
