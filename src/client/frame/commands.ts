// src/client/frame/commands.ts
//
// Everything that can be done, as one flat list: the actions, each switch, each
// value of a choice. The palette (Ctrl+K) searches it.

import { runHref, setHref, type Setting, type Settings } from '../render/settings';
import { stepped, valueText, type Send } from './controls';

export interface Command {
  label: string;
  /** What to type in Neovim for the same. */
  command?: string;
  /** "on", "off", or "now" for the value that holds. */
  state?: string;
  run: () => void;
}

function settingCommands(s: Setting, send: Send): Command[] {
  const set = (value: boolean | number | string) => () => send(setHref(s.id, value));
  const named = (arg: string): string | undefined => s.command && `${s.command} ${arg}`;
  if (s.kind === 'switch') {
    const on = s.value === true;
    // "sync" pauses and resumes; the others take on and off.
    const command = s.command === 'sync' ? 'sync toggle' : named(on ? 'off' : 'on');
    return [{ label: s.label, command, state: on ? 'on' : 'off', run: set(!on) }];
  }
  if (s.id === 'browser.zoom') {
    return [
      { label: `${s.label}: larger`, command: named('+'), run: set(stepped(s, 1)) },
      { label: `${s.label}: smaller`, command: named('-'), run: set(stepped(s, -1)) },
      { label: `${s.label}: 100%`, command: named('reset'), run: set(1) },
    ];
  }
  // Light or dark is half of the name of a theme: no command says it alone.
  const command = s.id === 'scheme' ? () => undefined : named;
  return s.values.map(value => ({
    label: `${s.label}: ${valueText(s.id, value)}`,
    command: command(value),
    state: value === s.value ? 'now' : undefined,
    run: set(value),
  }));
}

export function neovimCommands(settings: Settings, send: Send): Command[] {
  return [
    ...settings.actions.flatMap(action => [
      { label: action.label, command: action.command, run: () => send(runHref(action.id)) },
      ...action.args.map(arg => ({
        label: `${action.label}: ${valueText(action.id, arg)}`,
        command: action.command && `${action.command} ${arg}`,
        run: () => send(runHref(action.id, arg)),
      })),
    ]),
    ...settings.items.flatMap(item => settingCommands(item, send)),
  ];
}

/** The entries in which every word of `query` is found; those that begin with it first. */
export function findCommands(all: Command[], query: string): Command[] {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  if (words.length === 0) return all;
  const hits = all.filter(entry => {
    const text = `${entry.label} :mdview ${entry.command ?? ''}`.toLowerCase();
    return words.every(word => text.includes(word));
  });
  const starts = (entry: Command): boolean => entry.label.toLowerCase().startsWith(words[0]);
  return [...hits.filter(starts), ...hits.filter(entry => !starts(entry))];
}
