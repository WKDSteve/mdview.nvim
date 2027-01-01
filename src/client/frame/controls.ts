// src/client/frame/controls.ts
//
// One row per setting: a switch, a list, a number or a text, built from what
// Neovim says about it. A control shows what Neovim reports: after a change the
// new state comes back and `update` puts it in, also when it was refused.

import { resetHref, runHref, setHref } from '../render/settings';
import type { Setting, SettingAction, SettingValue } from '../render/settings';
import { button, el } from './dom';

export type Send = (href: string) => void;

export interface Row {
  id: string;
  root: HTMLElement;
  update(setting: Setting): void;
}

const WORDS: Record<string, string> = {
  hljs: 'highlight.js',
  shiki: 'Shiki',
  nvim: 'as in Neovim',
  'browser.behavior/reuse': 'is shown here',
  'browser.behavior/new_tab': 'opens a tab',
  'browser.behavior/manual': 'changes nothing',
  'scroll_sync_mode/top': 'near the top',
  'scroll_sync_mode/cursor': 'as in Neovim',
  'browser.display_lang_trigger/idle': 'when you pause',
  'browser.display_lang_trigger/save': 'when you save',
  'browser.display_lang_trigger/manual': 'on request',
  'browser.display_lang/off': 'the original',
};

/** What a value is called in the page. */
export function valueText(id: string, value: string): string {
  return WORDS[`${id}/${value}`] ?? WORDS[value] ?? value.replaceAll('_', ' ');
}

/** `value` moved by `by` steps, inside the limits and without 0.30000000000000004. */
export function stepped(setting: Setting, by: number): number {
  const step = setting.step ?? 1;
  const moved = Math.round((Number(setting.value) + by * step) / step) * step;
  const inside = Math.min(setting.max ?? Infinity, Math.max(setting.min ?? -Infinity, moved));
  return Number(inside.toFixed(4));
}

interface Field {
  root: HTMLElement;
  /** The element the label belongs to, if there is one. */
  input?: HTMLElement;
  show(setting: Setting): void;
}

function switchField(change: (value: SettingValue) => void): Field {
  const input = el('input', { type: 'checkbox', role: 'switch', class: 'mdf-switch' });
  input.addEventListener('change', () => change(input.checked));
  return { root: input, input, show: s => (input.checked = s.value === true) };
}

function choiceField(change: (value: SettingValue) => void): Field {
  const input = el('select');
  let shown = '';
  input.addEventListener('change', () => change(input.value));
  return {
    root: input,
    input,
    show(s) {
      const key = s.values.join('\n');
      if (key !== shown) {
        shown = key;
        input.replaceChildren(
          ...s.values.map(value => el('option', { value }, valueText(s.id, value))),
        );
      }
      input.value = String(s.value);
    },
  };
}

function textField(id: string, change: (value: SettingValue) => void): Field {
  const list = el('datalist', { id: `${id}-values` });
  const input = el('input', {
    type: 'text',
    list: list.id,
    autocomplete: 'off',
    spellcheck: 'false',
  });
  input.addEventListener('change', () => change(input.value.trim()));
  return {
    root: el('span', { class: 'mdf-field' }, input, list),
    input,
    show(s) {
      list.replaceChildren(...s.values.map(value => el('option', { value })));
      // Not while it is typed into.
      if (document.activeElement !== input) input.value = String(s.value);
    },
  };
}

function numberField(change: (value: SettingValue) => void): Field {
  const input = el('input', { type: 'number' });
  input.addEventListener('change', () => {
    if (input.value !== '' && input.validity.valid) change(Number(input.value));
  });
  return {
    root: input,
    input,
    show(s) {
      for (const name of ['min', 'max'] as const) input.setAttribute(name, String(s[name] ?? ''));
      input.step = String(s.step ?? 'any');
      if (document.activeElement !== input) input.value = String(s.value);
    },
  };
}

/** The text size: smaller, how much, larger. */
function zoomField(label: string, change: (value: SettingValue) => void): Field {
  let current: Setting | null = null;
  const move = (by: number): void => {
    if (!current) return;
    // At once, so that quick clicks add up before Neovim has answered.
    const value = stepped(current, by);
    show({ ...current, value });
    change(value);
  };
  const output = el('output');
  const show = (s: Setting): void => {
    current = s;
    output.textContent = `${Math.round(Number(s.value) * 100)}%`;
  };
  return {
    root: el(
      'span',
      { class: 'mdf-stepper', role: 'group', 'aria-label': label },
      button({ text: '−', name: 'Smaller', class: 'mdf-step', onClick: () => move(-1) }),
      output,
      button({ text: '+', name: 'Larger', class: 'mdf-step', onClick: () => move(1) }),
    ),
    show,
  };
}

/**
 * The row of `setting`. `scope` keeps the ids of two rows for the same setting
 * apart; `full` adds what the options window says: where the value comes from.
 */
export function settingRow(setting: Setting, scope: string, send: Send, full = false): Row {
  const id = `${scope}-${setting.id.replaceAll('.', '-')}`;
  const change = (value: SettingValue): void => send(setHref(setting.id, value));
  let field: Field;
  if (setting.id === 'browser.zoom') field = zoomField(setting.label, change);
  else if (setting.kind === 'switch') field = switchField(change);
  else if (setting.kind === 'choice') field = choiceField(change);
  else if (setting.kind === 'number') field = numberField(change);
  else field = textField(id, change);

  const hints = [setting.hint, setting.later ? 'From the next start on' : undefined].filter(
    (hint): hint is string => hint !== undefined,
  );
  const hint = hints.length > 0 && el('small', { id: `${id}-hint` }, hints.join('. '));
  const label = field.input
    ? el('label', { for: id }, setting.label)
    : el('span', {}, setting.label);
  if (field.input) {
    field.input.id = id;
    if (hint) field.input.setAttribute('aria-describedby', hint.id);
  }
  const origin = el('span', { class: 'mdf-origin' });
  const root = el(
    'div',
    { class: 'mdf-row', title: setting.command ? `:MDView ${setting.command}` : setting.id },
    el('span', { class: 'mdf-row-text' }, label, hint),
    full && origin,
    field.root,
  );

  const update = (s: Setting): void => {
    field.show(s);
    if (!full) return;
    const parts: Node[] = [];
    if (s.fromConfig) {
      const title = 'setup() names it: a change here ends with the session';
      parts.push(el('span', { title }, 'from your config'));
    }
    if (s.changed) {
      const name = `Reset: ${s.label}`;
      const onClick = (): void => send(resetHref(s.id));
      parts.push(button({ text: 'Reset', name, class: 'mdf-link', onClick }));
    }
    refocus(origin, parts);
  };
  update(setting);
  return { id: setting.id, root, update };
}

/** Replace what is in `origin`; a focused button that goes hands the focus to its row. */
function refocus(origin: HTMLElement, parts: Node[]): void {
  const focused = origin.contains(document.activeElement);
  origin.replaceChildren(...parts);
  if (focused) {
    const next = origin.querySelector('button') ?? origin.nextElementSibling;
    const target = next?.matches('button, input, select')
      ? next
      : next?.querySelector('button, input');
    (target as HTMLElement | null | undefined)?.focus({ preventScroll: true });
  }
}

/** The button of an action; one that takes an argument has a list next to it. */
export function actionRow(action: SettingAction, send: Send): HTMLElement {
  const title =
    action.command && `:MDView ${action.command}${action.inNvim ? ' (shown in Neovim)' : ''}`;
  if (action.args.length === 0) {
    return button({ text: action.label, title, onClick: () => send(runHref(action.id)) });
  }
  const list = el(
    'select',
    { 'aria-label': `${action.label}: which` },
    ...action.args.map(value => el('option', { value }, valueText(action.id, value))),
  );
  return el(
    'span',
    { class: 'mdf-action' },
    button({ text: action.label, title, onClick: () => send(runHref(action.id, list.value)) }),
    list,
  );
}
