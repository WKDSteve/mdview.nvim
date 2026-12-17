// src/client/render/toast.ts
//
// A short message for the person at the preview ("Not saved: …"). One
// persistent live region whose text is replaced, so a second message does not
// pile up on top of the first and a screen reader announces each change (a
// freshly inserted element is often skipped). The text is set as text, never as
// markup: some messages come from Neovim.

const ID = 'mdview-toast';
const MAX_LENGTH = 200;
const SHOW_MS = 4000;
/** A message with a button stays long enough to read it and reach the button. */
const SHOW_ACTION_MS = 12000;
const MAX_LABEL = 40;

/** A button of a message: what it says and what a click does. */
export interface ToastAction {
  label: string;
  onClick: () => void;
}

let timer: ReturnType<typeof setTimeout> | null = null;

/**
 * Create the (empty) live region. Call it at boot: a region that is inserted
 * and filled in the same task is often not announced, one that was already in
 * the page when its text changes is.
 */
export function initToast(doc: Document = document): HTMLElement {
  let el = doc.getElementById(ID);
  if (!el) {
    el = doc.createElement('div');
    el.id = ID;
    el.className = 'mdview-toast';
    el.setAttribute('role', 'status');
    el.setAttribute('aria-live', 'polite');
    doc.body.appendChild(el);
  }
  return el;
}

/** What a message says, which picks its color: success, neutral, caution, failure. */
export const TOAST_KINDS = ['ok', 'info', 'warn', 'error'] as const;
export type ToastKind = (typeof TOAST_KINDS)[number];

/** `value` if it is a known kind; anything else is an error (the safe, loud one). */
export function toastKind(value: unknown): ToastKind {
  return TOAST_KINDS.find(kind => kind === value) ?? 'error';
}

/** Show `message` for a few seconds, in the color of its `kind` (default: error). */
export function showToast(
  message: string,
  doc: Document = document,
  kind: ToastKind = 'error',
  action?: ToastAction,
): void {
  const el = initToast(doc);
  el.textContent = message.slice(0, MAX_LENGTH);
  el.classList.toggle('mdview-toast-actionable', action !== undefined);
  if (action) {
    const button = doc.createElement('button');
    button.type = 'button';
    button.className = 'mdview-toast-action';
    button.textContent = action.label.slice(0, MAX_LABEL);
    button.addEventListener('click', () => {
      // Once: the request it redoes is gone after that.
      button.disabled = true;
      action.onClick();
    });
    el.append(button);
  }
  for (const k of TOAST_KINDS) el.classList.toggle(`mdview-toast-${k}`, k === kind);
  el.classList.add('mdview-toast-on');

  if (timer !== null) clearTimeout(timer);
  timer = setTimeout(
    () => {
      const shown = doc.getElementById(ID);
      if (shown) {
        shown.classList.remove('mdview-toast-on', 'mdview-toast-actionable');
        shown.textContent = '';
      }
      timer = null;
    },
    action ? SHOW_ACTION_MS : SHOW_MS,
  );
}
