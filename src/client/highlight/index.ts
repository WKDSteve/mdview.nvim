// src/client/highlight/index.ts
//
// Code-fence highlighting dispatcher. The highlighter is chosen per session via
// the ?hl= URL param (set from browser.highlighter on the Lua side) and its
// implementation is dynamically imported, so an unselected highlighter is never
// pulled into the loaded bundle — zero cost when off or when another one is
// chosen.
//
// "nvim" is the odd one out: it paints from colors Neovim sends over the /spans
// channel rather than tokenizing anything itself, and hands the blocks it has
// no colors for to highlight.js. It therefore loads both modules.

export type HighlighterName = 'hljs' | 'shiki' | 'nvim' | 'none';

/** Map the ?hl= param to a highlighter; defaults to highlight.js. */
export function parseHighlighter(param: string | null | undefined): HighlighterName {
  if (param === 'shiki') return 'shiki';
  if (param === 'nvim') return 'nvim';
  if (param === 'none') return 'none';
  return 'hljs';
}

type Applier = (root: HTMLElement) => void | Promise<void>;

/** One load per highlighter: the settings can switch to another one. */
const loads = new Map<HighlighterName, Promise<Applier>>();

function loadApplier(name: Exclude<HighlighterName, 'none'>): Promise<Applier> {
  let load = loads.get(name);
  if (!load) {
    load = (async () => {
      if (name === 'shiki') return (await import('./shiki')).highlightAll;
      if (name === 'nvim') return (await import('./nvim')).highlightAll;
      return (await import('./hljs')).highlightAll;
    })();
    loads.set(name, load);
  }
  return load;
}

/**
 * Highlight all code blocks under `root` with the chosen highlighter. Safe to
 * call after every render; the implementation module is loaded once and reused.
 * Never throws — a highlighter failure must not blank the preview.
 */
export async function highlight(name: HighlighterName, root: HTMLElement): Promise<void> {
  if (name === 'none') return;
  try {
    const apply = await loadApplier(name);
    await apply(root);
  } catch (err) {
    console.error('[mdview] highlighter failed', err);
  }
}
