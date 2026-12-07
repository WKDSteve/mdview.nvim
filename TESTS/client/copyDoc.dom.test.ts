// @vitest-environment jsdom
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { buildCopyContent, selectedRange } from '../../src/client/render/copyDoc';
import { installCopyMenu, writeClipboard } from '../../src/client/render/copyMenu';

// The shape the WASM renderer emits: hard line breaks, source-position spans.
const PAGE = `<h2 data-sourcepos="1:1-1:7"><span data-sp="1:4:1:7">Plan</span></h2>
<p data-sourcepos="3:1-4:6"><span data-sp="3:1:3:5">-&gt; one</span><br />
<span data-sp="4:1:4:5">-&gt; two</span></p>
<ul>
<li>a <a href="https://example.com/kb">KB</a>
<ol>
<li>deep</li>
</ol>
</li>
<li><input type="checkbox" checked="" disabled="" /> done</li>
</ul>
<pre><code class="language-sh"><span style="color:red">ls</span>
  -l
</code></pre>
<table><thead><tr><th>k</th><th>v</th></tr></thead><tbody><tr><td>1</td><td>2</td></tr></tbody></table>
<div data-private=""><p>secret</p></div>
<p><img src="/asset?key=k&amp;path=a.png&amp;token=SECRET" alt="shot" /> <a href="other.md">other</a></p>
<div class="mdview-cursor-bar"></div>`;

let container: HTMLElement;

beforeEach(() => {
  document.body.innerHTML = '';
  container = document.createElement('div');
  container.innerHTML = PAGE;
  document.body.append(container);
});

describe('buildCopyContent', () => {
  it('keeps line breaks and paragraphs in the plain text', () => {
    expect(buildCopyContent(container, null).text).toBe(
      'Plan\n\n-> one\n-> two\n\n- a KB (https://example.com/kb)\n  1. deep\n- ☑ done\n\n' +
        'ls\n  -l\n\nk\tv\n1\t2\n\nshot other',
    );
  });

  it('puts clean HTML next to it', () => {
    const { html } = buildCopyContent(container, null);
    expect(html).toContain('<p>-&gt; one<br>');
    expect(html).toContain('<a href="https://example.com/kb">KB</a>');
    expect(html).toContain('<pre><code>ls\n  -l\n</code></pre>');
    expect(html).not.toMatch(/data-|<span|<input|<img|SECRET|secret|mdview-|other\.md/);
  });

  it('copies a private block only once it is revealed', () => {
    container.querySelector('[data-private]')!.setAttribute('data-revealed', '');
    expect(buildCopyContent(container, null).text).toContain('secret');
  });

  it('copies nothing from inside a blurred block', () => {
    const range = document.createRange();
    range.selectNodeContents(container.querySelector('[data-private] p')!);
    expect(buildCopyContent(container, range)).toEqual({ html: '', text: '' });
  });

  it('keeps the list around a selection of its items', () => {
    const range = document.createRange();
    range.selectNodeContents(container.querySelector('ul')!);
    window.getSelection()!.removeAllRanges();
    window.getSelection()!.addRange(range);
    const content = buildCopyContent(container, selectedRange(container, window.getSelection()));
    expect(content.html.startsWith('<ul>')).toBe(true);
    expect(content.text.startsWith('- a KB')).toBe(true);
    expect(content.text).not.toContain('Plan');
  });
});

describe('partial selections', () => {
  const select = (start: Node, end: Node = start): Range => {
    const range = document.createRange();
    range.setStartBefore(start);
    range.setEndAfter(end);
    return range;
  };

  it('copies words out of a list item as text, not as a list', () => {
    const link = container.querySelector('li a')!;
    const { html, text } = buildCopyContent(container, select(link));
    expect(html).not.toMatch(/<(ul|li)/);
    expect(text).toBe('KB (https://example.com/kb)');
  });

  it('keeps the numbers of a numbered list and the block with the cursor', () => {
    container.innerHTML = '<ol class="mdview-cursor-paragraph"><li>a</li><li>b</li><li>c</li></ol>';
    expect(buildCopyContent(container, null).text).toBe('1. a\n2. b\n3. c');
    const items = container.querySelectorAll('li');
    expect(buildCopyContent(container, select(items[1], items[2])).text).toBe('2. b\n3. c');
  });
});

describe('copy menu', () => {
  const item = (format: string): HTMLButtonElement =>
    document.querySelector(`.mdview-copy-menu [data-format="${format}"]`)!;
  const menu = (): HTMLElement => document.querySelector('.mdview-copy-menu')!;

  it('opens from the button and copies the document', async () => {
    const write = vi.fn().mockResolvedValue(undefined);
    const notify = vi.fn();
    installCopyMenu(container, { write, notify });
    document.querySelector<HTMLButtonElement>('.mdview-copy-button')!.click();
    expect(menu().hidden).toBe(false);
    item('rich').click();
    await Promise.resolve();
    expect(menu().hidden).toBe(true);
    expect(write.mock.calls[0][0].text).toContain('-> one\n-> two');
    expect(write.mock.calls[0][1]).toBe('rich');
    expect(notify).toHaveBeenCalledWith('Document copied as rich text', true);
  });

  it('opens on right-click, but leaves links and Shift to the browser', () => {
    installCopyMenu(container, { write: vi.fn(), notify: vi.fn() });
    const fire = (el: Element, shiftKey = false): boolean =>
      el.dispatchEvent(
        new MouseEvent('contextmenu', { bubbles: true, cancelable: true, shiftKey }),
      );
    expect(fire(container.querySelector('a')!)).toBe(true);
    expect(fire(container.querySelector('h2')!, true)).toBe(true);
    expect(menu().hidden).toBe(true);
    expect(fire(container.querySelector('h2')!)).toBe(false);
    expect(menu().hidden).toBe(false);
  });

  it('reaches the clipboard through the copy event without the async API', async () => {
    const data: Record<string, string> = {};
    document.execCommand = vi.fn(() => {
      const ev = new Event('copy', { cancelable: true });
      Object.assign(ev, {
        clipboardData: { setData: (type: string, value: string) => (data[type] = value) },
      });
      document.dispatchEvent(ev);
      return true;
    });
    await writeClipboard({ html: '<p>x</p>', text: 'x' }, 'rich');
    expect(data).toEqual({ 'text/html': '<p>x</p>', 'text/plain': 'x' });
  });
});
