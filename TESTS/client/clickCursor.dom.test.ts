// @vitest-environment jsdom
//
// A click in the preview becomes a source position for the Neovim cursor.

import { describe, it, expect, vi } from 'vitest';
import { installClickCursor, sourcePointAt } from '../../src/client/render/clickCursor';

function page(html: string): HTMLElement {
  const root = document.createElement('div');
  root.innerHTML = html;
  document.body.replaceChildren(root);
  return root;
}

const text = (root: HTMLElement, selector: string): Text =>
  root.querySelector(selector)!.firstChild as Text;

describe('sourcePointAt', () => {
  it('counts bytes from the start of a mapped run', () => {
    const root = page('<p data-sourcepos="3:1-3:20"><span data-sp="3:5:3:20">äb cd</span></p>');
    expect(sourcePointAt(root, text(root, 'span'), 2)).toEqual({ line: 3, col: 4 + 3 });
  });

  it('finds line and column inside a fenced code block', () => {
    const root = page('<pre data-sourcepos="2:1-5:3"><code>one\ntwo\n</code></pre>');
    expect(sourcePointAt(root, text(root, 'code'), 6)).toEqual({ line: 4, col: 2 });
  });

  it('uses the line element of the source view', () => {
    const root = page('<div data-line="7" data-sourcepos="7:1-7:3">abc</div>');
    expect(sourcePointAt(root, text(root, 'div div'), 2)).toEqual({ line: 7, col: 2 });
  });

  it('falls back to the first line of the block', () => {
    const root = page(
      '<table data-sourcepos="9:1-11:3"><tbody><tr><td>x</td></tr></tbody></table>',
    );
    expect(sourcePointAt(root, text(root, 'td'), 1)).toEqual({ line: 9, col: 0 });
    expect(sourcePointAt(page('<p>no position</p>'), document.body, 0)).toBeNull();
  });
});

describe('installClickCursor', () => {
  function setup(html: string, enabled = true) {
    const root = page(html);
    const send = vi.fn();
    installClickCursor(root, { isEnabled: () => enabled, send, caretAt: () => null });
    return { root, send };
  }
  const click = (el: Element, init: MouseEventInit = {}) =>
    el.dispatchEvent(new window.MouseEvent('click', { bubbles: true, cancelable: true, ...init }));

  it('sends at least the line for a click on an image', () => {
    const { root, send } = setup('<p data-sourcepos="4:1-4:9"><img alt="x"></p>');
    click(root.querySelector('img')!);
    expect(send).toHaveBeenCalledWith({ line: 4, col: 0 });
  });

  it('leaves links, inputs and private blocks their own click', () => {
    const { root, send } = setup(
      '<p data-sourcepos="1:1-1:9"><a href="x.md">a</a><input type="checkbox"></p>' +
        '<div data-private data-sourcepos="3:1-3:9"><p>secret</p></div>',
    );
    click(root.querySelector('a')!);
    click(root.querySelector('input')!);
    click(root.querySelector('[data-private] p')!);
    expect(send).not.toHaveBeenCalled();
  });

  it('ignores a drag and a click with a modifier, and does nothing when off', () => {
    const { root, send } = setup('<p data-sourcepos="1:1-1:9">text</p>');
    const p = root.querySelector('p')!;
    p.dispatchEvent(new window.MouseEvent('mousedown', { bubbles: true, clientX: 0 }));
    click(p, { clientX: 40 });
    click(p, { ctrlKey: true });
    expect(send).not.toHaveBeenCalled();
    const off = setup('<p data-sourcepos="1:1-1:9">text</p>', false);
    click(off.root.querySelector('p')!);
    expect(off.send).not.toHaveBeenCalled();
  });
});
