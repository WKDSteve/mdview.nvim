// TESTS/client/theme.dom.test.ts
// @vitest-environment jsdom
// A theme change swaps the one stylesheet and leaves nothing of the old look.

import { beforeEach, describe, expect, it, vi } from 'vitest';
import { applyTheme, currentTheme, themeChoice } from '../../src/client/themes/theme';

// Vitest does not build stylesheets: their addresses would all be empty.
vi.mock('../../src/client/themes/catppuccin.css?url', () => ({ default: '/catppuccin.css' }));
vi.mock('../../src/client/themes/dark-dimmed.css?url', () => ({ default: '/dark-dimmed.css' }));
vi.mock('../../src/client/themes/github.css?url', () => ({ default: '/github.css' }));
vi.mock('../../src/client/themes/plain.css?url', () => ({ default: '/plain.css' }));
vi.mock('../../src/client/themes/tokyonight.css?url', () => ({ default: '/tokyonight.css' }));

const palette = 'nvim' + '_101010'.repeat(11);
const root = document.documentElement;
const links = () => [...document.head.querySelectorAll('link')];
const settle = (link: HTMLLinkElement, type: 'load' | 'error' = 'load') =>
  link.dispatchEvent(new Event(type));
const tick = () => new Promise(resolve => setTimeout(resolve, 0));

async function show(value: string): Promise<void> {
  const before = links().length;
  const done = applyTheme(value);
  if (links().length > before) settle(links()[links().length - 1]);
  await done;
}

beforeEach(() => {
  document.head.replaceChildren();
  root.removeAttribute('data-theme');
  root.removeAttribute('style');
});

describe('applyTheme', () => {
  it('keeps the old sheet until the new one is there, then only the new one', async () => {
    await show('github');
    const old = links()[0];
    const later = document.head.appendChild(document.createElement('style'));
    const done = applyTheme('plain-dark');
    expect(links()).toHaveLength(2);
    expect(old.isConnected).toBe(true);
    settle(links()[1]);
    await done;
    expect(links()).toHaveLength(1);
    expect(old.isConnected).toBe(false);
    expect(links()[0].nextSibling).toBe(later);
    expect(root.getAttribute('data-theme')).toBe('dark');
  });

  it('takes a pinned scheme and a Neovim palette off again', async () => {
    await show(palette);
    expect(root.style.getPropertyValue('--md-bg')).toBe('#101010');
    expect(root.getAttribute('data-theme')).toBe('dark');
    await show('plain');
    expect(root.style.length).toBe(0);
    expect(root.hasAttribute('data-theme')).toBe(false);
  });

  it('shows the later of two changes, whichever sheet arrives first', async () => {
    await show('github');
    const first = applyTheme('plain');
    const second = applyTheme('catppuccin-light');
    const [, newer, older] = links();
    const pair = [newer, older];
    for (const link of pair) settle(link);
    await Promise.all([first, second]);
    expect(links()).toHaveLength(1);
    expect(links()[0].getAttribute('href')).toBe(themeChoice('catppuccin').url);
    expect(root.getAttribute('data-theme')).toBe('light');
  });

  it('stays as it is when a sheet cannot be loaded, and starts with github then', async () => {
    const start = applyTheme('plain');
    settle(links()[0], 'error');
    await tick();
    settle(links()[0]);
    await start;
    expect(links()[0].getAttribute('href')).toBe(themeChoice('github').url);
    const change = applyTheme('catppuccin');
    settle(links()[1], 'error');
    await change;
    expect(links()).toHaveLength(1);
    expect(currentTheme()).toBe('github');
  });

  it('reads names as the command does', () => {
    expect(themeChoice('no-such-theme').url).toBe(themeChoice('github').url);
    expect(themeChoice('dark-dimmed')).toMatchObject({ scheme: null });
    expect(themeChoice('dark-dimmed').url).not.toBe(themeChoice('github').url);
  });
});
