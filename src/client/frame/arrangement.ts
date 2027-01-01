// src/client/frame/arrangement.ts
//
// How a person arranged the frame: which panel is open, the outline, the rail
// with icons only, the width of the text. Kept in this browser; it says nothing
// about the document and Neovim need not know it.

export const PANELS = ['files', 'view', 'write', 'present', 'language', 'session'] as const;
export type PanelId = (typeof PANELS)[number];

export interface Arrangement {
  side: boolean;
  panel: PanelId;
  outline: boolean;
  icons: boolean;
  wide: boolean;
}

const KEY = 'mdview-frame';
const DEFAULT: Arrangement = {
  side: true,
  panel: 'view',
  outline: true,
  icons: false,
  wide: false,
};

type Store = Pick<Storage, 'getItem' | 'setItem'>;

function defaultStore(): Store | null {
  try {
    return window.localStorage;
  } catch {
    return null;
  }
}

export function readArrangement(store: Store | null = defaultStore()): Arrangement {
  const out = { ...DEFAULT };
  try {
    const raw: unknown = JSON.parse(store?.getItem(KEY) ?? 'null');
    if (typeof raw !== 'object' || raw === null) return out;
    const kept = raw as Record<string, unknown>;
    for (const name of ['side', 'outline', 'icons', 'wide'] as const) {
      const value = kept[name];
      if (typeof value === 'boolean') out[name] = value;
    }
    out.panel = PANELS.find(id => id === kept.panel) ?? out.panel;
  } catch {
    /* as it comes */
  }
  return out;
}

export function writeArrangement(value: Arrangement, store: Store | null = defaultStore()): void {
  try {
    store?.setItem(KEY, JSON.stringify(value));
  } catch {
    /* then it comes as it does at first */
  }
}
