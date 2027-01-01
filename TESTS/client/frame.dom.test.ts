// @vitest-environment jsdom
// TESTS/client/frame.dom.test.ts
// The controls around the document: what they show comes from Neovim, what they
// change is asked of it, and the plain preview comes back as it was.

import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readArrangement, writeArrangement } from '../../src/client/frame/arrangement';
import { findCommands, neovimCommands } from '../../src/client/frame/commands';
import { stepped, valueText } from '../../src/client/frame/controls';
import { factsOf, shortPath } from '../../src/client/frame/facts';
import { ANSWER_MS, createFrame, type Frame } from '../../src/client/frame';
import { matches } from '../../src/client/frame/options';
import { installControlsButton } from '../../src/client/render/controlsButton';
import { parseSettings, type Settings } from '../../src/client/render/settings';
import { applyGroups } from '../../src/client/render/tabBar';

const item = (id: string, group: string, more: Record<string, unknown>) => ({
  id,
  group,
  label: id,
  kind: 'switch',
  value: false,
  ...more,
});

function settings(edit = false): Settings {
  return parseSettings({
    items: [
      item('scheme', 'appearance', {
        label: 'Light or dark',
        kind: 'choice',
        value: 'system',
        values: ['system', 'light', 'dark'],
        command: 'theme',
      }),
      item('browser.zoom', 'appearance', {
        label: 'Text size',
        kind: 'number',
        value: 1,
        min: 0.5,
        max: 3,
        step: 0.1,
        command: 'zoom',
      }),
      item('browser.images', 'reading', {
        label: 'Pictures',
        kind: 'choice',
        value: 'off',
        values: ['inline', 'off'],
        command: 'images',
        fromConfig: true,
        changed: true,
      }),
      item('edit_blocks', 'writing', {
        label: 'Edit in the page',
        value: edit,
        command: 'edit',
      }),
      item('scroll_sync', 'presenting', { label: 'Scroll sync', later: true }),
      item('follow', 'presenting', { label: 'Scroll along', value: true, command: 'sync' }),
    ],
    actions: [
      { id: 'log', group: 'session', label: 'Show the log', command: 'log', args: ['warn'] },
    ],
    locked: [{ id: 'server_port', why: 'is settled before the page exists' }],
  })!;
}

describe('the lists', () => {
  it('offers every action, switch and value with its command', () => {
    const sent: string[] = [];
    const all = neovimCommands(settings(), href => sent.push(href));
    const by = (label: string) => all.find(c => c.label === label)!;
    expect(by('Show the log: warn').command).toBe('log warn');
    expect(by('Edit in the page')).toMatchObject({ command: 'edit on', state: 'off' });
    expect(by('Scroll along').command).toBe('sync toggle');
    expect(by('Pictures: off').state).toBe('now');
    expect(by('Light or dark: dark').command).toBeUndefined();
    by('Edit in the page').run();
    by('Text size: larger').run();
    by('Show the log').run();
    expect(sent).toEqual([
      'mdview-set:edit_blocks=true',
      'mdview-set:browser.zoom=1.1',
      'mdview-run:log',
    ]);
  });

  it('finds by words in any order, the beginning first', () => {
    const all = neovimCommands(settings(), () => undefined);
    expect(findCommands(all, 'dark light')[0].label).toMatch(/^Light or dark/);
    expect(findCommands(all, ':mdview zoom reset').map(c => c.label)).toEqual(['Text size: 100%']);
    expect(findCommands(all, 'zzz')).toEqual([]);
    const pictures = settings().items[2];
    expect(matches(pictures, 'images inline')).toBe(true);
    expect(matches(pictures, 'zoom')).toBe(false);
  });

  it('steps without rounding errors and inside the limits', () => {
    const zoom = settings().items[1];
    expect(stepped({ ...zoom, value: 1.2 }, 1)).toBe(1.3);
    expect(stepped({ ...zoom, value: 3 }, 1)).toBe(3);
    expect(valueText('browser.link_click', 'new_tab')).toBe('new tab');
  });

  it('counts words, lines and tasks', () => {
    expect(factsOf('# One two\n\n- [x] a\n- [ ] b\n1. [X] c\n')).toEqual({
      words: 5,
      lines: 5,
      done: 2,
      tasks: 3,
    });
    expect(factsOf('').lines).toBe(0);
    expect(shortPath('C:\\a\\b\\c\\d.md')).toEqual({ folder: 'b / c', name: 'd.md' });
  });

  it('keeps the arrangement, and only what it knows of it', () => {
    const kept = new Map<string, string>();
    const store = {
      getItem: (k: string) => kept.get(k) ?? null,
      setItem: (k: string, v: string) => void kept.set(k, v),
    };
    const own = { side: false, panel: 'write', outline: false, icons: true, wide: true } as const;
    writeArrangement(own, store);
    expect(readArrangement(store)).toEqual(own);
    kept.set('mdview-frame', '{"panel":"x","side":"no"}');
    expect(readArrangement(store)).toMatchObject({ panel: 'view', side: true });
  });
});

describe('the frame', () => {
  let root: HTMLElement;
  let sent: string[];
  let frame: Frame;
  const hide = vi.fn();
  const $ = <T extends HTMLElement = HTMLElement>(selector: string): T =>
    document.querySelector<T>(selector)!;

  beforeEach(() => {
    vi.useFakeTimers();
    localStorage.clear();
    vi.stubGlobal('matchMedia', () => ({
      matches: false,
      addEventListener: () => undefined,
      removeEventListener: () => undefined,
    }));
    // jsdom has the element without its methods.
    HTMLDialogElement.prototype.show = function () {
      this.open = true;
    };
    HTMLDialogElement.prototype.close = function () {
      this.open = false;
    };
    document.body.innerHTML =
      '<div id="mdview-root"><h1 data-sourcepos="1:1-1:5">One</h1></div>' +
      '<div class="mdview-view-switch"></div><button class="mdview-copy-button">Copy</button>';
    root = $('#mdview-root');
    sent = [];
    hide.mockClear();
    frame = createFrame({
      container: root,
      send: href => sent.push(href),
      text: () => '# One\n',
      document: () => '/a/b/c.md',
      hide,
    });
  });
  afterEach(() => {
    frame.hide();
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it('asks Neovim, and shows what it says', () => {
    frame.show();
    expect(sent).toEqual(['mdview-set:list']);
    frame.settings(settings());
    expect($('#mdf-status').textContent).toContain('Neovim connected');
    const pictures = $<HTMLSelectElement>('#mdf-s-browser-images');
    expect(pictures.value).toBe('off');
    pictures.value = 'inline';
    pictures.dispatchEvent(new Event('change'));
    expect(sent.at(-1)).toBe('mdview-set:browser.images=inline');
    // Refused: what Neovim says is what is shown, in the same element.
    frame.settings(settings());
    expect($('#mdf-s-browser-images')).toBe(pictures);
    expect(pictures.value).toBe('off');
  });

  it('says so when Neovim does not answer, and asks again', () => {
    frame.show();
    vi.advanceTimersByTime(ANSWER_MS);
    expect($('#mdf-side').textContent).toContain('Neovim does not answer');
    $<HTMLButtonElement>('#mdf-side .mdf-button').click();
    expect(sent).toEqual(['mdview-set:list', 'mdview-set:list']);
    frame.settings(settings());
    expect($('#mdf-side').textContent).not.toContain('does not answer');
  });

  it('leaves the document where it is and gives everything back', () => {
    const before = document.body.innerHTML;
    frame.show();
    expect(root.parentElement).toBe(document.body);
    expect($('#mdf-docbar .mdview-copy-button')).not.toBeNull();
    frame.hide();
    expect(document.body.innerHTML).toBe(before);
    expect(document.body.className).toBe('');
  });

  it('marks what setup() says and resets it', () => {
    frame.show();
    frame.settings(settings());
    $('#mdf-rail [title="Options"]').click();
    const search = $<HTMLInputElement>('#mdf-options input[type=search]');
    search.value = 'images';
    search.dispatchEvent(new Event('input'));
    const row = $('#mdf-o-browser-images').closest('.mdf-row')!;
    expect(row.textContent).toContain('from your config');
    row.querySelector('button')!.click();
    expect(sent.at(-1)).toBe('mdview-set:reset:browser.images');
    const last = Array.from(document.querySelectorAll<HTMLElement>('.mdf-group')).at(-1)!;
    last.click();
    expect($('.mdf-pane').textContent).toContain('server_port');
  });

  it('shows file names as text', () => {
    frame.show();
    const name = '<img src=x>.md';
    const buffers = [{ id: 3, name, md: true, modified: true, current: false }];
    frame.groups([{ id: 1, nr: 1, current: true, buffers }]);
    $('#mdf-rail [title="Files"]').click();
    expect($('#mdf-side img')).toBeNull();
    $('.mdf-file').click();
    expect(sent.at(-1)).toBe('mdview-tab:1/3');
  });
});

describe('the button of the plain preview', () => {
  it('stands in the group bar, and at the edge without it', () => {
    document.body.innerHTML = '<div id="mdview-root"></div>';
    const button = installControlsButton(() => undefined);
    const node = document.querySelector('.mdview-controls-button')!;
    expect(node.parentElement).toBe(document.body);
    applyGroups([{ id: 1, nr: 1, current: true, buffers: [] }], () => undefined);
    button.place();
    expect(node.parentElement?.id).toBe('mdview-groupbar');
    applyGroups(false, () => undefined);
    button.place();
    expect(node.parentElement).toBe(document.body);
  });
});
