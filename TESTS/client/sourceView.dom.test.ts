// @vitest-environment jsdom
import { beforeEach, describe, expect, it } from 'vitest';
import { buildCopyContent, selectionContent } from '../../src/client/render/copyDoc';
import { parseControl } from '../../src/client/render/controlMessage';
import { pickScrollTarget } from '../../src/client/render/scrollSync';
import { hiddenLines, renderSource } from '../../src/client/render/sourceView';
import { installViewSwitch, readViewState } from '../../src/client/render/viewSwitch';

const DOC = [
  '# Title',
  '',
  '<script>x</script>  *raw*\t[a](b.md)',
  '```private',
  'secret one',
  'secret two',
  '```',
  'after',
  '',
].join('\n');
const RANGES = [4, 7];

let container: HTMLElement;

beforeEach(() => {
  document.body.innerHTML = '';
  container = document.createElement('div');
  document.body.append(container);
});

const lines = () => Array.from(container.querySelectorAll<HTMLElement>('.mdview-src-line'));

function showSource(text = DOC, ranges: number[] = RANGES): void {
  container.classList.add('mdview-source-view');
  renderSource(container, text, ranges);
}

describe('renderSource', () => {
  it('shows every line unchanged and numbered, as text', () => {
    showSource();
    expect(lines().map(l => l.textContent)).toEqual(DOC.split('\n').slice(0, -1));
    expect(lines().map(l => l.dataset.line)).toEqual(['1', '2', '3', '4', '5', '6', '7', '8']);
    expect(container.querySelector('script')).toBeNull();
  });

  it('wraps the content of a private block, not its fences', () => {
    showSource();
    const hidden = container.querySelector('[data-private]') as HTMLElement;
    expect(hidden.textContent).toBe('secret onesecret two');
    expect(hidden.dataset.sourcepos).toBe('5:1-6:10');
    expect(container.querySelectorAll('[data-private]')).toHaveLength(1);
  });

  it('hides everything of a range that does not open with a fence, and an open block', () => {
    expect(hiddenLines(['<div data-private>', 'x', '</div>'], [1, 3])).toEqual([true, true, true]);
    expect(hiddenLines(['```private', 'x', 'y'], [1, 3])).toEqual([false, true, true]);
  });

  it('hides a private fence the renderer does not report', () => {
    const footnote = ['x', '[^n]: note', '    ```private', '    s', '    ```', 'y'];
    expect(hiddenLines(footnote, [])).toEqual([false, false, false, true, false, false]);
    const comment = ['<!--', '~~~~private', 's', '~~~', 't', '~~~~', '-->'];
    expect(hiddenLines(comment, [])).toEqual([false, false, true, true, true, false, false]);
  });

  it('keeps the line mapping scroll sync and the cursor use', () => {
    showSource();
    expect(pickScrollTarget(container, 8)?.el.textContent).toBe('after');
    expect(pickScrollTarget(container, 6)?.el.textContent).toBe('secret two');
  });
});

describe('copying from the source view', () => {
  it('gives the Markdown without blurred lines, and all of it once revealed', () => {
    showSource();
    const hidden = DOC.split('\n')
      .slice(0, -1)
      .filter(l => !l.startsWith('secret'))
      .join('\n');
    expect(buildCopyContent(container, null).text).toBe(hidden);
    container.classList.add('mdview-reveal-all');
    expect(buildCopyContent(container, null).text).toBe(DOC.slice(0, -1));
    expect(buildCopyContent(container, null).html).toContain('&lt;script&gt;');
  });

  it('gives exactly the selected characters of a selection', () => {
    showSource();
    const range = document.createRange();
    range.setStart(lines()[0].firstChild as Node, 2);
    range.setEnd(lines()[2].firstChild as Node, 8);
    document.getSelection()?.removeAllRanges();
    document.getSelection()?.addRange(range);
    expect(selectionContent(container, document.getSelection())?.text).toBe('Title\n\n<script>');
  });

  it('leaves a blurred line out of a selection across it', () => {
    showSource();
    const range = document.createRange();
    range.setStart(lines()[3].firstChild as Node, 0);
    range.setEnd(lines()[7].firstChild as Node, 5);
    expect(buildCopyContent(container, range).text).toBe('```private\n```\nafter');
  });

  it('keeps CRLF line ends', () => {
    showSource('a\r\nb\r\n', []);
    expect(buildCopyContent(container, null).text).toBe('a\r\nb\r');
    expect(lines()[0].textContent).toBe('a');
  });
});

describe('view switch', () => {
  const memory = () => {
    const map = new Map<string, string>();
    return {
      getItem: (k: string) => map.get(k) ?? null,
      setItem: (k: string, v: string) => void map.set(k, v),
    };
  };
  const button = (label: string) =>
    Array.from(document.querySelectorAll<HTMLButtonElement>('.mdview-view-switch button')).find(
      b => b.textContent === label,
    ) as HTMLButtonElement;
  const install = (storage = memory(), blocked: () => string | null = () => null) => {
    const seen: boolean[] = [];
    const notices: string[] = [];
    const view = installViewSwitch(container, {
      token: 't',
      key: 'k',
      storage,
      blocked,
      notify: m => notices.push(m),
      rerender: () => seen.push(view.isSource()),
    });
    return { view, seen, notices, storage };
  };
  const shortcut = () =>
    document.dispatchEvent(
      new KeyboardEvent('keydown', { code: 'KeyS', altKey: true, shiftKey: true }),
    );

  it('switches by button and key and shows the state as aria-pressed', () => {
    const { view, seen } = install();
    expect(button('Rendered').getAttribute('aria-pressed')).toBe('true');
    expect(button('Wrap').hidden).toBe(true);
    button('Source').click();
    expect(button('Source').getAttribute('aria-pressed')).toBe('true');
    expect(container.classList.contains('mdview-source-view')).toBe(true);
    expect(button('Wrap').hidden).toBe(false);
    shortcut();
    expect(view.isSource()).toBe(false);
    expect(seen).toEqual([true, false]);
  });

  it('remembers view and wrapping for this session only', () => {
    const { storage } = install();
    button('Source').click();
    button('Wrap').click();
    expect(readViewState('t', 'k', storage)).toEqual({ source: true, wrap: false });
    expect(readViewState('other', 'k', storage)).toEqual({ source: false, wrap: true });
    document.body.append(container);
    expect(install(storage).view.isSource()).toBe(true);
  });

  it('stays put while something blocks the switch', () => {
    const { view, seen, notices } = install(memory(), () => 'Close the block editor first');
    view.toggle();
    expect(view.isSource()).toBe(false);
    expect(seen).toEqual([]);
    expect(notices).toEqual(['Close the block editor first']);
  });

  it('is hidden for a document without a rendered form', () => {
    const { view } = install();
    view.set(true);
    view.setAvailable(false);
    expect(view.isSource()).toBe(false);
    expect((document.querySelector('.mdview-view-switch') as HTMLElement).hidden).toBe(true);
    view.setAvailable(true);
    expect(view.isSource()).toBe(true);
  });

  // Why Neovim sends a control again only to a tab that missed it
  // (lua/mdview/adapter/control.lua): a "toggle" that arrives twice undoes
  // itself, and the page loaded again boots in the view it remembered.
  it('undoes a toggle that arrives twice, also for the page loaded again', () => {
    const { view, storage } = install();
    const apply = (json: string) => {
      const msg = parseControl(json);
      if (msg?.sourceView === 'toggle') view.toggle();
      else if (msg?.sourceView !== undefined) view.set(msg.sourceView);
    };
    apply('{"sourceView":"toggle"}');
    expect(view.isSource()).toBe(true);
    expect(readViewState('t', 'k', storage).source).toBe(true);
    apply('{"sourceView":"toggle"}');
    expect(view.isSource()).toBe(false);
    expect(readViewState('t', 'k', storage).source).toBe(false);
  });

  it('is reachable from Neovim', () => {
    expect(parseControl('{"sourceView":true}')?.sourceView).toBe(true);
    expect(parseControl('{"sourceView":"toggle"}')?.sourceView).toBe('toggle');
    expect(parseControl('{"sourceView":"yes"}')?.sourceView).toBeUndefined();
  });
});
