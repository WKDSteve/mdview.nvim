// TESTS/client/settings.test.ts
// What the page is told it may switch in Neovim: only well-formed entries count,
// and the requests are the ones lua/mdview/core/settings.lua reads.

import { describe, expect, it } from 'vitest';
import { parseControl } from '../../src/client/render/controlMessage';
import {
  parseSettings,
  resetHref,
  runHref,
  setHref,
  SETTINGS_LIST_HREF,
} from '../../src/client/render/settings';

const item = {
  id: 'browser.zoom',
  group: 'appearance',
  label: 'Text size',
  kind: 'number',
  value: 1.2,
  min: 0.5,
  max: 3,
  step: 0.1,
  command: 'zoom',
  fromConfig: true,
  changed: true,
};

describe('settings of the page', () => {
  it('reads the three lists', () => {
    const settings = parseSettings({
      items: [item],
      actions: [{ id: 'log', group: 'session', label: 'Log', command: 'log', args: ['warn', 3] }],
      locked: [{ id: 'debug', why: 'for development' }, { id: 'x' }],
    });
    expect(settings?.items).toEqual([
      { ...item, hint: undefined, values: [], later: false, fromConfig: true, changed: true },
    ]);
    expect(settings?.actions[0]).toMatchObject({ id: 'log', inNvim: false, args: ['warn'] });
    expect(settings?.locked).toEqual([{ id: 'debug', why: 'for development' }]);
  });

  it('leaves out an entry whose value is not of its kind', () => {
    const bad = [
      { ...item, value: '1.2' },
      { ...item, kind: 'switch' },
      { ...item, kind: 'toString' },
      { ...item, label: '' },
      null,
      'x',
    ];
    expect(parseSettings({ items: bad })).toEqual({ items: [], actions: [], locked: [] });
    expect(parseSettings({ items: 'x' })).toBeUndefined();
    expect(parseSettings(null)).toBeUndefined();
  });

  it('comes with a control message, next to the other live fields', () => {
    const msg = parseControl(
      JSON.stringify({
        settings: { items: [item] },
        theme: 'plain',
        highlighter: 'shiki',
        externalLinks: 'same_tab',
        linkClick: 'new_tab',
        syncCheckboxes: false,
        syncFields: 'no',
      }),
    );
    expect(msg?.settings?.items).toHaveLength(1);
    expect(msg).toMatchObject({
      theme: 'plain',
      highlighter: 'shiki',
      externalLinks: 'same_tab',
      linkClick: 'new_tab',
      syncCheckboxes: false,
    });
    expect(msg?.syncFields).toBeUndefined();
  });

  it('builds the requests', () => {
    expect(SETTINGS_LIST_HREF).toBe('mdview-set:list');
    expect(setHref('edit_blocks', true)).toBe('mdview-set:edit_blocks=true');
    expect(setHref('browser.zoom', 1.5)).toBe('mdview-set:browser.zoom=1.5');
    expect(resetHref('browser.zoom')).toBe('mdview-set:reset:browser.zoom');
    expect(runHref('stop')).toBe('mdview-run:stop');
    expect(runHref('log', 'warn')).toBe('mdview-run:log=warn');
  });
});
