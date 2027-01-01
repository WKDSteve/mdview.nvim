// src/client/themes/theme.ts
//
// The look of the page: one stylesheet per theme, in one <link> that is swapped
// when the theme changes (`:MDView theme`, the settings), so no rule of the old
// theme stays behind. A theme is a CSS file in this folder, an entry below and a
// name in lua/mdview/bindings/usrcmds/theme.lua.

import catppuccinUrl from './catppuccin.css?url';
import darkDimmedUrl from './dark-dimmed.css?url';
import githubUrl from './github.css?url';
import plainUrl from './plain.css?url';
import tokyonightUrl from './tokyonight.css?url';
import { applyNvimTheme, clearNvimTheme, parseNvimTheme } from './nvimPalette';

const THEME_URLS = new Map<string, string>([
  ['github', githubUrl],
  ['dark-dimmed', darkDimmedUrl],
  ['plain', plainUrl],
  ['tokyonight', tokyonightUrl],
  ['catppuccin', catppuccinUrl],
]);

export interface ThemeChoice {
  url: string;
  /** Light or dark as the theme's name pins it; null follows the OS. */
  scheme: 'light' | 'dark' | null;
  /** The colors of a Neovim colorscheme, set over the plain theme. */
  palette: Record<string, string> | null;
}

/** What a theme value means; an unknown name is the GitHub look. */
export function themeChoice(value: string): ThemeChoice {
  const palette = parseNvimTheme(value);
  if (palette) return { url: plainUrl, scheme: null, palette };
  const suffixed = /^(.*)-(light|dark)$/.exec(value);
  return {
    url: THEME_URLS.get(suffixed ? suffixed[1] : value) ?? githubUrl,
    scheme: suffixed ? (suffixed[2] as 'light' | 'dark') : null,
    palette: null,
  };
}

const LINK_ID = 'mdview-theme';
let latest = 0;
let shown = 'github';

/** The theme value shown, or on its way. */
export function currentTheme(): string {
  return shown;
}

function loadSheet(url: string, doc: Document): Promise<HTMLLinkElement> {
  return new Promise((resolve, reject) => {
    const link = doc.createElement('link');
    link.rel = 'stylesheet';
    link.href = url;
    link.addEventListener('load', () => resolve(link), { once: true });
    link.addEventListener(
      'error',
      () => {
        link.remove();
        reject(new Error(`stylesheet not loaded: ${url}`));
      },
      { once: true },
    );
    // In the place of the old one: a sheet added later (code colors) stays later.
    const old = doc.getElementById(LINK_ID);
    if (old) old.after(link);
    else doc.head.append(link);
  });
}

/**
 * Show the theme `value` (`?theme=`, the `theme` control). The old sheet stays
 * until the new one is there, so the page is never without one; of two changes
 * in a row the later one wins. A sheet that cannot be loaded leaves the page as
 * it is, or, on the first call, falls back to the GitHub look.
 */
export async function applyTheme(value: string, doc: Document = document): Promise<void> {
  const mine = ++latest;
  const before = shown;
  shown = value;
  const choice = themeChoice(value);
  const root = doc.documentElement;
  const old = doc.getElementById(LINK_ID);
  let link: HTMLLinkElement | null = null;
  if (!old || old.getAttribute('href') !== choice.url) {
    try {
      link = await loadSheet(choice.url, doc);
    } catch (err) {
      console.error('[mdview] failed to load theme', value, err);
      if (mine === latest) shown = old ? before : 'github';
      if (old || choice.url === githubUrl) return;
      link = await loadSheet(githubUrl, doc);
    }
    if (mine !== latest) {
      link.remove();
      return;
    }
    doc.getElementById(LINK_ID)?.remove();
    link.id = LINK_ID;
  }
  clearNvimTheme(root);
  if (choice.palette) {
    // Inline on <html>, so they win over the sheet's.
    applyNvimTheme(choice.palette, root);
  } else if (choice.scheme) {
    root.setAttribute('data-theme', choice.scheme);
  }
}
