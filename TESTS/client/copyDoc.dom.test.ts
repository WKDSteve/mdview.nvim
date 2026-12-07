// @vitest-environment jsdom
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { buildCopyContent, selectionContent } from '../../src/client/render/copyDoc';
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
    const content = selectionContent(container, window.getSelection())!;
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

describe('review findings', () => {
  const text = (html: string): string => {
    container.innerHTML = html;
    return buildCopyContent(container, null).text;
  };

  it('writes a footnote reference as [1] and drops the way back', () => {
    expect(
      text(
        '<p>100<sup><a href="#fn-1">1</a></sup></p>' +
          '<ol><li><p>estimated <a href="#fnref-1">↩</a></p></li></ol>',
      ),
    ).toBe('100[1]\n\n1. estimated');
  });

  it('leaves hidden and password values behind', () => {
    expect(text('<p>a<input type="hidden" value="s1"><input type="password" value="s2"></p>')).toBe(
      'a',
    );
  });

  it('keeps an empty first table cell', () => {
    expect(text('<table><tr><th></th><th>Q1</th></tr></table>')).toBe('\tQ1');
  });

  it('adds no empty item after a triple click', () => {
    container.innerHTML = '<ul><li>one</li><li>two</li></ul>';
    const [one, two] = Array.from(container.querySelectorAll('li'));
    const range = document.createRange();
    range.setStart(one.firstChild!, 0);
    range.setEnd(two, 0);
    expect(buildCopyContent(container, range).text).toBe('- one');
  });

  it('copies only nested items without an empty parent', () => {
    container.innerHTML = '<ul><li>parent<ul><li>a</li><li>b</li></ul></li></ul>';
    const range = document.createRange();
    range.selectNodeContents(container.querySelector('ul ul')!);
    expect(buildCopyContent(container, range).text).toBe('- a\n- b');
  });

  it('numbers a long list without searching it for every item', () => {
    container.innerHTML = `<ol>${'<li>x</li>'.repeat(600)}</ol>`;
    const from = vi.spyOn(Array, 'from');
    expect(buildCopyContent(container, null).text.endsWith('600. x')).toBe(true);
    const listCopies = from.mock.results.filter(r => (r.value as unknown[]).length === 600);
    from.mockRestore();
    expect(listCopies.length).toBeLessThan(10);
  });

  it('still copies the selection after a re-render', () => {
    const write = vi.fn().mockResolvedValue(undefined);
    installCopyMenu(container, { write, notify: vi.fn() });
    const range = document.createRange();
    range.selectNodeContents(container.querySelector('h2')!);
    window.getSelection()!.removeAllRanges();
    window.getSelection()!.addRange(range);
    document.querySelector<HTMLButtonElement>('.mdview-copy-button')!.click();
    container.innerHTML = '<p>new</p>';
    document.querySelector<HTMLButtonElement>('[data-format="plain"]')!.click();
    expect(write.mock.calls[0][0].text).toBe('Plan');
  });
});

describe('Ctrl+C', () => {
  const press = (): { data: Record<string, string>; handled: boolean } => {
    const data: Record<string, string> = {};
    const ev = new Event('copy', { bubbles: true, cancelable: true });
    Object.assign(ev, {
      clipboardData: { setData: (type: string, value: string) => (data[type] = value) },
    });
    document.body.dispatchEvent(ev);
    return { data, handled: ev.defaultPrevented };
  };

  it('copies the cleaned content, also after select all', () => {
    const own = document.createElement('div');
    own.innerHTML = '<p>shown</p><div data-private=""><p>secret</p></div>';
    document.body.replaceChildren(own);
    installCopyMenu(own, { notify: vi.fn() });
    window.getSelection()!.selectAllChildren(document.body);
    const { data, handled } = press();
    expect(handled).toBe(true);
    expect(data['text/plain']).toBe('shown');
    expect(data['text/html']).not.toContain('secret');
  });

  it('leaves a selection outside the document to the browser', () => {
    const own = document.createElement('div');
    const other = document.createElement('p');
    other.textContent = 'outside';
    document.body.replaceChildren(own, other);
    installCopyMenu(own, { notify: vi.fn() });
    window.getSelection()!.selectAllChildren(other);
    expect(press().handled).toBe(false);
  });
});

describe('second review', () => {
  it('takes every range of a selection', () => {
    container.innerHTML = '<p>alpha</p><p>beta</p><p>gamma</p>';
    const ranges = Array.from(container.querySelectorAll('p'), p => {
      const range = document.createRange();
      range.selectNodeContents(p);
      return range;
    });
    const selection = {
      isCollapsed: false,
      rangeCount: 2,
      getRangeAt: (i: number) => ranges[i * 2],
    } as unknown as Selection;
    expect(selectionContent(container, selection)!.text).toBe('alpha\ngamma');
  });

  it('copies part of a link as plain words', () => {
    container.innerHTML = '<p><a href="https://example.com/abc">example abc</a></p>';
    const word = container.querySelector('a')!.firstChild!;
    const range = document.createRange();
    range.setStart(word, 8);
    range.setEnd(word, 11);
    expect(buildCopyContent(container, range).text).toBe('abc');
  });

  it('keeps the spaces of inline code and skips folded content', () => {
    container.innerHTML =
      '<p>run <code>grep "a  b"</code></p><details><summary>more</summary>folded</details>';
    expect(buildCopyContent(container, null).text).toBe('run grep "a  b"\n\nmore');
  });

  it('handles Ctrl+C with a focused checkbox, and a dragged selection', () => {
    const own = document.createElement('div');
    own.innerHTML = '<p><input type="checkbox"> ok <img src="/asset?token=T" alt="pic"></p>';
    document.body.replaceChildren(own);
    installCopyMenu(own, { notify: vi.fn() });
    own.querySelector('input')!.focus();
    window.getSelection()!.selectAllChildren(own);
    for (const [type, key] of [
      ['copy', 'clipboardData'],
      ['dragstart', 'dataTransfer'],
    ]) {
      const data: Record<string, string> = {};
      const ev = new Event(type, { bubbles: true, cancelable: true });
      Object.assign(ev, {
        [key]: {
          clearData: () => {},
          setData: (kind: string, value: string) => (data[kind] = value),
        },
      });
      own.firstElementChild!.dispatchEvent(ev);
      expect(data['text/html']).toContain('pic');
      expect(data['text/html']).not.toContain('token');
    }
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
