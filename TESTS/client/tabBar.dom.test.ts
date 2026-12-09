// @vitest-environment jsdom
// tests/client/tabBar.dom.test.ts
//
// The bar of Neovim tabs: what it accepts from Neovim, what it shows, and what
// a click sends back.

import { afterEach, describe, it, expect, vi } from 'vitest';
import {
  applyTabs,
  MAX_TAB_NAME,
  MAX_TABS,
  parseTabs,
  tabHref,
  TAB_REFRESH_HREF,
  type TabEntry,
} from '../../src/client/render/tabBar';
import { parseControl } from '../../src/client/render/controlMessage';

const TABS: TabEntry[] = [
  { id: 1, nr: 1, name: 'README.md', md: true, current: false },
  { id: 7, nr: 2, name: 'notes.md', md: true, current: true },
  { id: 9, nr: 3, name: 'term://bash', md: false, current: false },
];

function buttons(): HTMLButtonElement[] {
  return [...document.querySelectorAll<HTMLButtonElement>('#mdview-tabbar button')];
}

describe('parseTabs', () => {
  it('keeps well-formed entries and drops broken ones', () => {
    const parsed = parseTabs([
      { id: 1, nr: 1, name: 'a.md', md: true, current: true },
      { id: 0, nr: 2, name: 'zero id' },
      { id: 2, nr: 2.5, name: 'fractional nr' },
      { id: 3, nr: 3, name: 5 },
      null,
      'x',
      { id: 4, nr: 4, name: 'b.md', md: 'yes', current: 1 },
    ]);
    expect(parsed).toEqual([
      { id: 1, nr: 1, name: 'a.md', md: true, current: true },
      { id: 4, nr: 4, name: 'b.md', md: false, current: false },
    ]);
  });

  it('is false to remove the bar, undefined for anything else', () => {
    expect(parseTabs(false)).toBe(false);
    expect(parseTabs(undefined)).toBeUndefined();
    expect(parseTabs(true)).toBeUndefined();
    expect(parseTabs({})).toBeUndefined();
  });

  it('caps the number of tabs and the length of a name', () => {
    const many = Array.from({ length: MAX_TABS + 5 }, (_, i) => ({
      id: i + 1,
      nr: i + 1,
      name: 'x'.repeat(500),
    }));
    const parsed = parseTabs(many) as TabEntry[];
    expect(parsed).toHaveLength(MAX_TABS);
    expect(parsed[0].name).toHaveLength(MAX_TAB_NAME);
  });

  it('comes through the control message', () => {
    expect(
      parseControl('{"tabs":[{"id":3,"nr":1,"name":"a.md","md":true,"current":true}]}')!.tabs,
    ).toEqual([{ id: 3, nr: 1, name: 'a.md', md: true, current: true }]);
    expect(parseControl('{"tabs":false}')!.tabs).toBe(false);
    expect(parseControl('{"tabs":"no"}')!.tabs).toBeUndefined();
  });
});

describe('applyTabs', () => {
  afterEach(() => {
    document.body.innerHTML = '';
    document.body.className = '';
  });

  it('shows one button per tab in a labelled nav, the current one marked', () => {
    document.body.innerHTML = '<div id="mdview-root"></div>';
    applyTabs(TABS, () => {});
    const nav = document.getElementById('mdview-tabbar')!;
    expect(nav.tagName).toBe('NAV');
    expect(nav.getAttribute('aria-label')).toBe('Neovim tabs');
    // Before #mdview-root, so it sits above the document.
    expect(document.body.firstElementChild).toBe(nav);
    expect(document.body.classList.contains('mdview-tabbar-on')).toBe(true);
    expect(buttons().map(b => b.textContent)).toEqual([
      '1 README.md',
      '2 notes.md',
      '3 term://bash',
    ]);
    expect(buttons().map(b => b.getAttribute('aria-current'))).toEqual([null, 'true', null]);
    expect(buttons()[2].classList.contains('mdview-tab-other')).toBe(true);
    expect(buttons().every(b => b.type === 'button')).toBe(true);
  });

  it('shows names as text, never as markup', () => {
    applyTabs(
      [{ id: 1, nr: 1, name: '<img src=x onerror=alert(1)>', md: true, current: true }],
      () => {},
    );
    expect(document.querySelector('#mdview-tabbar img')).toBeNull();
    expect(buttons()[0].textContent).toContain('<img');
  });

  it('sends the handle of a clicked tab, nothing for the current one', () => {
    const pick = vi.fn();
    applyTabs(TABS, pick);
    buttons()[0].click();
    buttons()[1].click();
    (buttons()[2].querySelector('.mdview-tab-name') as HTMLElement).click();
    expect(pick.mock.calls).toEqual([[1], [9]]);
  });

  it('marks nothing current by itself: the next list from Neovim moves it', () => {
    applyTabs(TABS, () => {});
    buttons()[0].click();
    expect(buttons()[1].getAttribute('aria-current')).toBe('true');
    applyTabs(
      TABS.map(t => ({ ...t, current: t.id === 1 })),
      () => {},
    );
    expect(buttons().map(b => b.getAttribute('aria-current'))).toEqual(['true', null, null]);
    // Rebuilt in place, one bar and one listener.
    expect(document.querySelectorAll('#mdview-tabbar')).toHaveLength(1);
  });

  it('keeps the keyboard focus on the same tab across a rebuild', () => {
    applyTabs(TABS, () => {});
    buttons()[2].focus();
    applyTabs(TABS, () => {});
    expect(document.activeElement?.getAttribute('data-tab')).toBe('9');
  });

  it('is removed by false or an empty list', () => {
    applyTabs(TABS, () => {});
    applyTabs(false, () => {});
    expect(document.getElementById('mdview-tabbar')).toBeNull();
    expect(document.body.classList.contains('mdview-tabbar-on')).toBe(false);
    applyTabs(TABS, () => {});
    applyTabs([], () => {});
    expect(document.getElementById('mdview-tabbar')).toBeNull();
  });
});

describe('the /nav hrefs', () => {
  it('match what Neovim looks for', () => {
    expect(tabHref(12)).toBe('mdview-tab:12');
    expect(TAB_REFRESH_HREF).toBe('mdview-tab:refresh');
  });
});
