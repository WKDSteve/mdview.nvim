// src/client/frame/palette.ts
//
// Ctrl+K: type a few letters, pick with the arrows, Enter. A combobox with its
// list in a modal dialog; the focus stays in the field.

import { findCommands, type Command } from './commands';
import { el, icon } from './dom';

export interface Palette {
  open(): void;
  close(): void;
}

export function createPalette(commands: () => Command[]): Palette {
  const input = el('input', {
    type: 'text',
    role: 'combobox',
    'aria-label': 'Command or option',
    'aria-expanded': 'true',
    'aria-controls': 'mdf-palette-list',
    'aria-autocomplete': 'list',
    placeholder: 'Type a command or an option',
    autocomplete: 'off',
    spellcheck: 'false',
  });
  const list = el('div', { id: 'mdf-palette-list', role: 'listbox', 'aria-label': 'Commands' });
  const empty = el('p', { class: 'mdf-empty', role: 'status' });
  const dialog = el(
    'dialog',
    { id: 'mdf-palette', class: 'mdf-window', 'aria-label': 'Commands', closedby: 'any' },
    el('div', { class: 'mdf-search' }, icon('find'), input),
    list,
    empty,
  );
  let all: Command[] = [];
  let hits: Command[] = [];
  let at = 0;

  const mark = (next: number): void => {
    list.children[at]?.setAttribute('aria-selected', 'false');
    at = next;
    const option = list.children[at];
    if (!option) {
      input.removeAttribute('aria-activedescendant');
      return;
    }
    option.setAttribute('aria-selected', 'true');
    input.setAttribute('aria-activedescendant', option.id);
    option.scrollIntoView?.({ block: 'nearest' });
  };
  const show = (): void => {
    hits = findCommands(all, input.value);
    list.replaceChildren(
      ...hits.map((hit, i) =>
        el(
          'div',
          { id: `mdf-hit-${i}`, role: 'option', 'aria-selected': 'false', 'data-hit': String(i) },
          el('span', {}, hit.label),
          hit.state && el('i', {}, hit.state),
          hit.command && el('code', {}, `:MDView ${hit.command}`),
        ),
      ),
    );
    list.hidden = hits.length === 0;
    empty.textContent = hits.length === 0 ? 'Nothing with that word' : '';
    at = 0;
    mark(0);
  };
  const run = (index: number): void => {
    const hit = hits[index];
    if (!hit) return;
    dialog.close();
    hit.run();
  };

  input.addEventListener('input', show);
  input.addEventListener('keydown', ev => {
    if (ev.isComposing) return;
    if (ev.key === 'Enter') {
      ev.preventDefault();
      run(at);
    } else if ((ev.key === 'ArrowDown' || ev.key === 'ArrowUp') && hits.length > 0) {
      ev.preventDefault();
      mark((at + (ev.key === 'ArrowDown' ? 1 : -1) + hits.length) % hits.length);
    }
  });
  // The focus stays in the field.
  list.addEventListener('mousedown', ev => ev.preventDefault());
  list.addEventListener('click', ev => {
    const option = (ev.target as Element).closest<HTMLElement>('[data-hit]');
    if (option) run(Number(option.dataset.hit));
  });
  // Where `closedby` is not known, a press beside the window closes it.
  if (!('closedBy' in HTMLDialogElement.prototype)) {
    dialog.addEventListener('click', ev => {
      if (ev.target === dialog) dialog.close();
    });
  }
  dialog.addEventListener('close', () => dialog.remove());

  return {
    open() {
      if (dialog.open) return;
      document.body.append(dialog);
      all = commands();
      input.value = '';
      dialog.showModal();
      show();
      input.focus();
    },
    close: () => dialog.close(),
  };
}
