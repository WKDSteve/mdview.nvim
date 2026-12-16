// src/client/render/barSwitch.ts
//
// Ctrl+ArrowLeft / Ctrl+ArrowRight anywhere in the preview: switch to the
// previous / next buffer of the current tab, as a click on it in the group bar
// would (render/tabBar). Without a group bar the buffer bar is used. The row
// wraps around: past its last buffer comes its first.
//
// Like a click, the key only asks Neovim; the bar moves its mark when Neovim
// reports the switch. A second press before that steps on from the buffer the
// first one asked for (within PENDING_MS), so quick presses do not all ask for
// the same buffer.
//
// The key is left alone in text fields (there Ctrl+Arrow jumps by words), with
// Alt, Shift or Meta held (Alt+Arrow moves a buffer, render/barReorder), while
// a dialog is open, and when something else already handled it.

/** How long a switch Neovim has not shown yet counts as where the next press starts. */
export const PENDING_MS = 1500;

const ENTRY = '.mdview-bufitem > button:first-child';

/** The buffer buttons of the row the keys switch in, or [] when there is none. */
function row(doc: Document): HTMLButtonElement[] {
  const group = doc.querySelector('#mdview-groupbar .mdview-tabgroup-current');
  const scope = group ?? doc.getElementById('mdview-bufferbar');
  if (!scope) return [];
  return Array.from(scope.querySelectorAll<HTMLButtonElement>(ENTRY)).filter(b => b.dataset.href);
}

function editable(target: EventTarget | null): boolean {
  const el = target as HTMLElement | null;
  if (!el || typeof el.closest !== 'function') return false;
  if (el.isContentEditable) return true;
  return (
    el.closest('input, textarea, select, [contenteditable=""], [contenteditable="true"]') !== null
  );
}

/**
 * The href of the buffer `step` places (-1 or +1) from `from` in `buttons`
 * (wrapping), or of the first / last one when `from` is not among them.
 */
export function neighbourHref(
  buttons: readonly HTMLButtonElement[],
  from: string | null,
  step: -1 | 1,
): string | undefined {
  const n = buttons.length;
  if (n === 0) return undefined;
  const at = from === null ? -1 : buttons.findIndex(b => b.dataset.href === from);
  const next = at < 0 ? (step > 0 ? 0 : n - 1) : (at + step + n) % n;
  const href = buttons[next]!.dataset.href;
  return href === from ? undefined : href;
}

/** Install Ctrl+Arrow buffer switching on `doc`; `onPick` gets the href to switch to. */
export function installBarSwitch(onPick: (href: string) => void, doc: Document = document): void {
  let pending: { href: string; at: number } | null = null;

  doc.addEventListener('keydown', event => {
    if (event.defaultPrevented) return;
    if (!event.ctrlKey || event.altKey || event.shiftKey || event.metaKey) return;
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    if (editable(event.target)) return;
    // A modal dialog (file picker, image viewer) is in front of the bars.
    if (doc.querySelector('dialog[open]')) return;
    const buttons = row(doc);
    if (buttons.length === 0) return;
    // The bar's arrows, not the page's: no sideways scroll or word jump.
    event.preventDefault();
    const current =
      buttons.find(b => b.getAttribute('aria-current') === 'true')?.dataset.href ?? null;
    let from = current;
    if (pending && Date.now() - pending.at <= PENDING_MS && pending.href !== current) {
      if (buttons.some(b => b.dataset.href === pending!.href)) from = pending.href;
    }
    const href = neighbourHref(buttons, from, event.key === 'ArrowLeft' ? -1 : 1);
    // Back to the shown buffer is a switch too when another one is on its way.
    if (!href) return;
    pending = { href, at: Date.now() };
    onPick(href);
  });
}
