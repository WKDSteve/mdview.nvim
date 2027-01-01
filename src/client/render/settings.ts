// src/client/render/settings.ts
//
// What the page may switch in Neovim: the lists Neovim sends (the `settings`
// control, lua/mdview/core/settings.lua) and the messages that change something.
// The page keeps no list of its own; what Neovim reports is what is shown, so a
// change that was refused goes back by itself.

export type SettingKind = 'switch' | 'choice' | 'number' | 'text';
export type SettingValue = boolean | number | string;

export interface Setting {
  id: string;
  group: string;
  label: string;
  hint?: string;
  kind: SettingKind;
  value: SettingValue;
  /** What a choice takes; what a text suggests. */
  values: string[];
  min?: number;
  max?: number;
  step?: number;
  /** The :MDView command that does the same. */
  command?: string;
  /** Applies at the next :MDView start. */
  later: boolean;
  /** setup() names it. */
  fromConfig: boolean;
  /** Not what setup() (or the default) says; `resetHref` takes it back. */
  changed: boolean;
}

export interface SettingAction {
  id: string;
  group: string;
  label: string;
  /** The :MDView command; missing in the local app. */
  command?: string;
  /** Shows something in Neovim, not in the page. */
  inNvim: boolean;
  args: string[];
}

export interface LockedOption {
  id: string;
  why: string;
}

export interface Settings {
  items: Setting[];
  actions: SettingAction[];
  locked: LockedOption[];
}

/** Asks Neovim for the lists; every later change is sent without asking. */
export const SETTINGS_LIST_HREF = 'mdview-set:list';

export function setHref(id: string, value: SettingValue): string {
  return `mdview-set:${id}=${String(value)}`;
}

export function resetHref(id: string): string {
  return `mdview-set:reset:${id}`;
}

export function runHref(id: string, arg?: string): string {
  return arg === undefined ? `mdview-run:${id}` : `mdview-run:${id}=${arg}`;
}

const VALUE_TYPE: Record<SettingKind, string> = {
  switch: 'boolean',
  choice: 'string',
  number: 'number',
  text: 'string',
};

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}

const text = (value: unknown): string | undefined =>
  typeof value === 'string' && value !== '' ? value : undefined;
const number = (value: unknown): number | undefined =>
  typeof value === 'number' && Number.isFinite(value) ? value : undefined;
const texts = (value: unknown): string[] =>
  Array.isArray(value) ? value.filter((v): v is string => typeof v === 'string') : [];

function parseItem(raw: unknown): Setting | null {
  if (!isObject(raw)) return null;
  const id = text(raw.id);
  const group = text(raw.group);
  const label = text(raw.label);
  if (!id || !group || !label || typeof raw.kind !== 'string') return null;
  if (!Object.hasOwn(VALUE_TYPE, raw.kind)) return null;
  const kind = raw.kind as SettingKind;
  if (typeof raw.value !== VALUE_TYPE[kind]) return null;
  return {
    id,
    group,
    label,
    hint: text(raw.hint),
    kind,
    value: raw.value as SettingValue,
    values: texts(raw.values),
    min: number(raw.min),
    max: number(raw.max),
    step: number(raw.step),
    command: text(raw.command),
    later: raw.later === true,
    fromConfig: raw.fromConfig === true,
    changed: raw.changed === true,
  };
}

function parseAction(raw: unknown): SettingAction | null {
  if (!isObject(raw)) return null;
  const id = text(raw.id);
  const group = text(raw.group);
  const label = text(raw.label);
  const command = text(raw.command);
  if (!id || !group || !label) return null;
  return { id, group, label, command, inNvim: raw.inNvim === true, args: texts(raw.args) };
}

function parseLocked(raw: unknown): LockedOption | null {
  if (!isObject(raw)) return null;
  const id = text(raw.id);
  const why = text(raw.why);
  return id && why ? { id, why } : null;
}

function list<T>(raw: unknown, parse: (entry: unknown) => T | null): T[] {
  if (!Array.isArray(raw)) return [];
  return raw.map(parse).filter((entry): entry is T => entry !== null);
}

/** The `settings` field of a control message; an entry that is not well formed is left out. */
export function parseSettings(raw: unknown): Settings | undefined {
  if (!isObject(raw) || !Array.isArray(raw.items)) return undefined;
  return {
    items: list(raw.items, parseItem),
    actions: list(raw.actions, parseAction),
    locked: list(raw.locked, parseLocked),
  };
}
