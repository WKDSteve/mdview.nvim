// @vitest-environment jsdom
//
// A Neovim palette in ?theme= becomes the theme's CSS variables; anything else
// in that parameter is not a palette.

import { describe, it, expect } from 'vitest';
import { parseNvimTheme, applyNvimTheme } from '../../src/client/themes/nvimPalette';

const value = (bg: string) =>
  ['nvim', 'eeeeee', bg, ...Array.from({ length: 8 }, () => '808080'), 'ff9900'].join('_');

describe('nvim theme', () => {
  it('sets the variables and the color scheme from the background', () => {
    const root = document.createElement('html');
    applyNvimTheme(parseNvimTheme(value('1a1b26'))!, root);
    expect(root.style.getPropertyValue('--md-bg')).toBe('#1a1b26');
    expect(root.style.getPropertyValue('--md-heading')).toBe('#ff9900');
    expect(root.getAttribute('data-theme')).toBe('dark');
    applyNvimTheme(parseNvimTheme(value('fafafa'))!, root);
    expect(root.getAttribute('data-theme')).toBe('light');
  });

  it('refuses anything that is not eleven hex colors', () => {
    for (const bad of ['github', 'nvim', 'nvim_red', `${value('000000')}_000000`, 'nvim_url(x)']) {
      expect(parseNvimTheme(bad)).toBeNull();
    }
  });
});
