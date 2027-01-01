// src/client/frame/facts.ts
//
// What the outline panel says about the document.

export interface Facts {
  words: number;
  lines: number;
  /** Task-list items, done and all. */
  done: number;
  tasks: number;
}

/** What begins a list item; its number and its box are no words. */
const MARKER = /^\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s)?/gm;

export function factsOf(text: string): Facts {
  const tasks = text.match(/^\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+\[[ xX]\](?=\s)/gm) ?? [];
  return {
    // Something with a letter or a digit in it: "-" and "##" are no words.
    words: text.replace(MARKER, '').match(/[^\s]*[\p{L}\p{N}][^\s]*/gu)?.length ?? 0,
    lines: text === '' ? 0 : text.replace(/\n$/, '').split('\n').length,
    done: tasks.filter(task => /\[[xX]\]$/.test(task)).length,
    tasks: tasks.length,
  };
}

/** The last parts of a path: what tells two documents apart. */
export function shortPath(path: string): { folder: string; name: string } {
  const parts = path.replaceAll('\\', '/').split('/').filter(Boolean);
  const name = parts.pop() ?? '';
  return { folder: parts.slice(-2).join(' / '), name };
}
