// src/client/frame/options.ts
//
// The options window: every setting in its group, a search over all of them,
// and the options only the config has, each with its reason. It does not block
// the page, so a change can be seen while it is open.

import type { Setting, Settings } from '../render/settings';
import { settingRow, type Row, type Send } from './controls';
import { button, el, icon } from './dom';

export const GROUPS: readonly { id: string; label: string }[] = [
  { id: 'appearance', label: 'Appearance' },
  { id: 'reading', label: 'Reading' },
  { id: 'writing', label: 'Writing' },
  { id: 'files', label: 'Files and bars' },
  { id: 'presenting', label: 'Presenting' },
  { id: 'language', label: 'Language' },
  { id: 'session', label: 'Session' },
];
const LOCKED = 'locked';

export interface OptionsWindow {
  toggle(group?: string): void;
  close(): void;
  update(settings: Settings): void;
}

/** Whether every word of `query` is in what is known about `s`. */
export function matches(s: Setting, query: string): boolean {
  const text = [s.label, s.hint, s.id, s.command, s.group, ...s.values].join(' ').toLowerCase();
  return query
    .toLowerCase()
    .split(/\s+/)
    .every(word => text.includes(word));
}

export function createOptions(send: Send): OptionsWindow {
  let settings: Settings = { items: [], actions: [], locked: [] };
  let group = GROUPS[0].id;
  let rows: Row[] = [];
  let shown = '';

  const input = el('input', {
    type: 'search',
    'aria-label': 'Search the options',
    placeholder: 'Search the options',
    autocomplete: 'off',
  });
  const groups = el('nav', { 'aria-label': 'Groups of options' });
  const pane = el('div', {
    class: 'mdf-pane',
    tabindex: '0',
    role: 'region',
    'aria-label': 'Options',
  });
  const dialog = el(
    'dialog',
    { id: 'mdf-options', class: 'mdf-window', 'aria-labelledby': 'mdf-options-title' },
    el(
      'div',
      { class: 'mdf-options-head' },
      el('h2', { id: 'mdf-options-title' }, 'Options'),
      el('div', { class: 'mdf-search' }, icon('find'), input),
      button({ icon: 'close', name: 'Close', class: 'mdf-icon-button', onClick: () => close() }),
    ),
    el('div', { class: 'mdf-options-body' }, groups, pane),
  );

  const section = (label: string, items: Setting[]): HTMLElement[] => {
    const made = items.map(item => settingRow(item, 'mdf-o', send, true));
    rows.push(...made);
    return [el('h3', {}, label), ...made.map(row => row.root)];
  };

  const draw = (): void => {
    const query = input.value.trim();
    const list = settings.items.filter(item => !query || matches(item, query));
    // The rows stay as they are while the same ones are shown: a list that is
    // open or a field that is typed into is not taken away by an answer.
    const ids = list.map(item => item.id);
    const key = JSON.stringify([query ? '' : group, settings.locked.length, ids]);
    if (key === shown) {
      for (const row of rows) {
        const item = settings.items.find(s => s.id === row.id);
        if (item) row.update(item);
      }
      return;
    }
    shown = key;
    rows = [];
    // The local app has fewer groups, and no config.
    const used = (id: string): boolean =>
      settings.items.length === 0 ||
      (id === LOCKED
        ? settings.locked.length > 0
        : id === group || settings.items.some(item => item.group === id));
    const all = [...GROUPS, { id: LOCKED, label: 'Only in the config' }];
    const buttons = all
      .filter(entry => used(entry.id))
      .map(entry => {
        const node = button({
          text: entry.label,
          class: 'mdf-group',
          onClick: () => {
            group = entry.id;
            input.value = '';
            draw();
            pane.scrollTop = 0;
          },
        });
        if (!query && entry.id === group) node.setAttribute('aria-current', 'true');
        return node;
      });
    const at = Array.from(groups.children).indexOf(document.activeElement as Element);
    groups.replaceChildren(...buttons);
    if (at >= 0) buttons[at]?.focus({ preventScroll: true });

    if (query) {
      const found = GROUPS.map(g => ({ ...g, items: list.filter(item => item.group === g.id) }));
      const parts = found.filter(g => g.items.length > 0).flatMap(g => section(g.label, g.items));
      pane.replaceChildren(
        ...(parts.length > 0
          ? parts
          : [el('p', { class: 'mdf-empty' }, 'No option with that word')]),
      );
    } else if (group === LOCKED) {
      pane.replaceChildren(
        el('h3', {}, 'Only in the config'),
        el('p', { class: 'mdf-note' }, 'Set these in setup(), and restart Neovim.'),
        el(
          'dl',
          { class: 'mdf-locked' },
          ...settings.locked.flatMap(o => [el('dt', {}, o.id), el('dd', {}, o.why)]),
        ),
      );
    } else {
      const label = GROUPS.find(g => g.id === group)?.label ?? group;
      pane.replaceChildren(
        ...section(
          label,
          list.filter(item => item.group === group),
        ),
      );
    }
  };

  let before: Element | null = null;
  const close = (): void => {
    if (!dialog.open) return;
    dialog.close();
    dialog.remove();
    if (before instanceof HTMLElement && before.isConnected) before.focus({ preventScroll: true });
  };
  input.addEventListener('input', draw);
  dialog.addEventListener('keydown', ev => {
    if (ev.key !== 'Escape') return;
    ev.preventDefault();
    ev.stopPropagation();
    // The first Escape empties the search.
    if (input.value !== '') {
      input.value = '';
      draw();
      input.focus();
    } else close();
  });

  return {
    toggle(next) {
      if (dialog.open && (next === undefined || next === group)) {
        close();
        return;
      }
      if (next) group = next;
      input.value = '';
      draw();
      if (dialog.open) return;
      before = document.activeElement;
      document.body.append(dialog);
      dialog.show();
      input.focus();
    },
    close,
    update(next) {
      settings = next;
      if (dialog.open) draw();
    },
  };
}
