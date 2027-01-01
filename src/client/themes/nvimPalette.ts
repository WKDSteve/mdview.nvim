// src/client/themes/nvimPalette.ts
//
// A Neovim colorscheme as theme: `?theme=nvim_<fg>_<bg>_…`, built by
// lua/mdview/core/nvim_theme.lua. The order below must match it.

const VARIABLES = [
  '--md-fg',
  '--md-bg',
  '--md-muted',
  '--md-border',
  '--md-code-bg',
  '--md-code-block-bg',
  '--md-link',
  '--md-quote-fg',
  '--md-table-stripe',
  '--md-mark-bg',
  '--md-heading',
];

const SHAPE = new RegExp(`^nvim(?:_[0-9a-f]{6}){${VARIABLES.length}}$`);

/** The colors of a theme value, or null when it is not a Neovim palette. */
export function parseNvimTheme(value: string): Record<string, string> | null {
  if (!SHAPE.test(value)) return null;
  const colors = value.split('_').slice(1);
  const out: Record<string, string> = {};
  VARIABLES.forEach((name, i) => (out[name] = `#${colors[i]}`));
  out['--md-border-muted'] = out['--md-border'];
  out['--md-quote-border'] = out['--md-border'];
  return out;
}

function isDark(hex: string): boolean {
  const n = parseInt(hex.slice(1), 16);
  return 0.2126 * (n >> 16) + 0.7152 * ((n >> 8) & 255) + 0.0722 * (n & 255) < 128;
}

/** Put the palette on <html>; light or dark follows its background. */
export function applyNvimTheme(colors: Record<string, string>, root: HTMLElement): void {
  for (const [name, value] of Object.entries(colors)) root.style.setProperty(name, value);
  const scheme = isDark(colors['--md-bg']) ? 'dark' : 'light';
  root.setAttribute('data-theme', scheme);
  root.style.colorScheme = scheme;
}

/** Take the palette, and light or dark, off `root` again. */
export function clearNvimTheme(root: HTMLElement): void {
  for (const name of [...VARIABLES, '--md-border-muted', '--md-quote-border']) {
    root.style.removeProperty(name);
  }
  root.style.removeProperty('color-scheme');
  root.removeAttribute('data-theme');
}
