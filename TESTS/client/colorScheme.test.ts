// Every theme must tell the browser whether it is light or dark, or scrollbars,
// form fields and dialogs stay light on a dark page.
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const css = (name: string): string =>
  readFileSync(new URL(`../../src/client/themes/${name}.css`, import.meta.url), 'utf8').replace(/\r/g, '');

describe('theme color-scheme', () => {
  it('follows the OS by default and a pinned data-theme', () => {
    const base = css('_base');
    expect(base).toContain(':root {\n  color-scheme: light dark;\n}');
    expect(base).toContain(":root[data-theme='light'] {\n  color-scheme: light;\n}");
    expect(base).toContain(":root[data-theme='dark'] {\n  color-scheme: dark;\n}");
  });

  it('is dark for the dark-only theme, after the shared rules', () => {
    const dimmed = css('dark-dimmed');
    expect(dimmed.indexOf('color-scheme: dark;')).toBeGreaterThan(dimmed.indexOf("@import './_base.css'"));
  });
});
