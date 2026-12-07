// src/client/render/viewSwitch.ts
//
// The "Rendered | Source" switch of the preview (Alt+Shift+S, :MDView source),
// the line-wrap button of the source view, and keeping the reading position
// across the switch. The choice is kept per tab in sessionStorage, tagged with
// the session token like the edit state (render/editState.ts); storage can be
// missing or throw, then a reload starts at the rendered view.

import { fractionInBlock, pickScrollTarget } from './scrollSync';
import { SOURCE_CLASS, WRAP_CLASS } from './sourceView';
import type { EditStateStorage } from './editState';

export interface ViewState {
  source: boolean;
  wrap: boolean;
}

const KEY_PREFIX = 'mdview-view:';
const DEFAULT_STATE: ViewState = { source: false, wrap: true };

function defaultStorage(): EditStateStorage | null {
  try {
    return window.sessionStorage;
  } catch {
    return null;
  }
}

export function readViewState(
  token: string,
  key: string,
  storage: EditStateStorage | null = defaultStorage(),
): ViewState {
  try {
    const raw = storage?.getItem(KEY_PREFIX + key) ?? null;
    const match = raw === null ? null : /^(.*):([01])([01])$/.exec(raw);
    if (match && match[1] === token) {
      return { source: match[2] === '1', wrap: match[3] === '1' };
    }
  } catch {
    /* fall back to the default */
  }
  return { ...DEFAULT_STATE };
}

export function writeViewState(
  token: string,
  key: string,
  state: ViewState,
  storage: EditStateStorage | null = defaultStorage(),
): void {
  try {
    storage?.setItem(
      KEY_PREFIX + key,
      `${token}:${state.source ? '1' : '0'}${state.wrap ? '1' : '0'}`,
    );
  } catch {
    /* a reload then starts at the rendered view */
  }
}

/** The source line at the top edge of the viewport, with the fraction inside it. */
export function topLine(container: HTMLElement): number | null {
  const top = container.getBoundingClientRect().top;
  for (const el of Array.from(container.querySelectorAll<HTMLElement>('[data-sourcepos]'))) {
    const rect = el.getBoundingClientRect();
    if (rect.height <= 0 || rect.bottom <= top + 1) continue;
    const match = /^(\d+):\d+-(\d+):/.exec(el.dataset.sourcepos ?? '');
    if (!match) continue;
    const start = Number(match[1]);
    const span = Number(match[2]) - start;
    const into = Math.max(0, Math.min(1, (top - rect.top) / rect.height));
    return start + into * span;
  }
  return null;
}

/** Scroll so that `line` (see topLine) is at the top of the viewport again. */
export function scrollToLine(container: HTMLElement, line: number): void {
  const target = pickScrollTarget(container, Math.floor(line));
  if (!target) {
    container.scrollTop = 0;
    return;
  }
  const rect = target.el.getBoundingClientRect();
  const blockTop = rect.top - container.getBoundingClientRect().top + container.scrollTop;
  container.scrollTop = blockTop + fractionInBlock(target, line) * rect.height;
}

export interface ViewSwitchOptions {
  token: string;
  key: string;
  /** Render the current document again, in the view `isSource()` now names. */
  rerender: () => void;
  /** A reason not to switch right now (an open block editor), else null. */
  blocked?: () => string | null;
  notify?: (message: string) => void;
  storage?: EditStateStorage | null;
}

export interface ViewSwitch {
  /** Whether the document on screen is to be shown as source. */
  isSource(): boolean;
  set(source: boolean): void;
  toggle(): void;
  /** Hide the switch for a document that has no rendered form (not Markdown). */
  setAvailable(available: boolean): void;
}

export function installViewSwitch(container: HTMLElement, options: ViewSwitchOptions): ViewSwitch {
  const doc = container.ownerDocument;
  const storage = options.storage === undefined ? defaultStorage() : options.storage;
  const state = readViewState(options.token, options.key, storage);
  let available = true;

  const bar = doc.createElement('div');
  bar.className = 'mdview-view-switch';
  bar.setAttribute('role', 'group');
  bar.setAttribute('aria-label', 'View');

  const button = (label: string, title: string, onClick: () => void): HTMLButtonElement => {
    const el = doc.createElement('button');
    el.type = 'button';
    el.textContent = label;
    el.title = title;
    el.addEventListener('mousedown', ev => ev.preventDefault()); // keeps a selection
    el.addEventListener('click', onClick);
    bar.append(el);
    return el;
  };

  const show = (): void => {
    const source = available && state.source;
    container.classList.toggle(SOURCE_CLASS, source);
    container.classList.toggle(WRAP_CLASS, source && state.wrap);
    rendered.setAttribute('aria-pressed', String(!state.source));
    sourceButton.setAttribute('aria-pressed', String(state.source));
    wrapButton.setAttribute('aria-pressed', String(state.wrap));
    wrapButton.hidden = !source;
    bar.hidden = !available;
  };

  const set = (source: boolean): void => {
    if (!available || source === state.source) return;
    const reason = options.blocked?.() ?? null;
    if (reason !== null) {
      options.notify?.(reason);
      return;
    }
    const line = topLine(container);
    state.source = source;
    writeViewState(options.token, options.key, state, storage);
    show();
    options.rerender();
    if (line !== null) scrollToLine(container, line);
  };

  const rendered = button('Rendered', 'Rendered view (Alt+Shift+S)', () => set(false));
  const sourceButton = button('Source', 'Markdown source (Alt+Shift+S)', () => set(true));
  const wrapButton = button('Wrap', 'Wrap long lines', () => {
    const line = topLine(container);
    state.wrap = !state.wrap;
    writeViewState(options.token, options.key, state, storage);
    show();
    if (line !== null) scrollToLine(container, line);
  });

  doc.addEventListener('keydown', ev => {
    // `code`, not `key`: with Alt held, `key` depends on the layout (macOS: "Í").
    if (!ev.altKey || !ev.shiftKey || ev.ctrlKey || ev.metaKey || ev.code !== 'KeyS') return;
    if (ev.repeat) return;
    ev.preventDefault();
    set(!state.source);
  });

  show();
  doc.body.append(bar);

  return {
    isSource: () => available && state.source,
    set,
    toggle: () => set(!state.source),
    setAvailable(next: boolean) {
      if (next === available) return;
      available = next;
      show();
    },
  };
}
