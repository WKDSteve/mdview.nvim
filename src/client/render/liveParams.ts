// src/client/render/liveParams.ts
//
// Settings that came after the page was opened, kept across a reload. The URL of
// a tab says how things were when it opened; a control message changes them, and
// a reload would forget that. They are stored per tab, tagged with the session
// token (as editState.ts does), under the names the URL uses.

import type { EditStateStorage } from './editState';

const KEY_PREFIX = 'mdview-params:';
/** The URL parameters a control message may replace. */
const NAMES = ['theme', 'hl', 'extlinks', 'linkclick', 'sync', 'fields', 'controls'] as const;
export type LiveParam = (typeof NAMES)[number];

function defaultStorage(): EditStateStorage | null {
  try {
    return window.sessionStorage;
  } catch {
    return null;
  }
}

function read(
  token: string,
  key: string,
  storage: EditStateStorage | null,
): Partial<Record<LiveParam, string>> {
  const out: Partial<Record<LiveParam, string>> = {};
  try {
    const raw: unknown = JSON.parse(storage?.getItem(KEY_PREFIX + key) ?? 'null');
    if (typeof raw !== 'object' || raw === null) return out;
    const { token: owner, params } = raw as { token?: unknown; params?: unknown };
    if (owner !== token || typeof params !== 'object' || params === null) return out;
    for (const name of NAMES) {
      const value = (params as Record<string, unknown>)[name];
      if (typeof value === 'string') out[name] = value;
    }
  } catch {
    /* the URL decides */
  }
  return out;
}

/** Put what this session changed since into the parameters of the URL. */
export function applyLiveParams(
  params: URLSearchParams,
  storage: EditStateStorage | null = defaultStorage(),
): void {
  const token = params.get('token');
  const key = params.get('key');
  if (!token || !key) return;
  for (const [name, value] of Object.entries(read(token, key, storage))) params.set(name, value);
}

/** Remember one changed parameter. Never throws. */
export function writeLiveParam(
  token: string,
  key: string,
  name: LiveParam,
  value: string,
  storage: EditStateStorage | null = defaultStorage(),
): void {
  try {
    const params = { ...read(token, key, storage), [name]: value };
    storage?.setItem(KEY_PREFIX + key, JSON.stringify({ token, params }));
  } catch {
    /* a reload then falls back to the URL */
  }
}
