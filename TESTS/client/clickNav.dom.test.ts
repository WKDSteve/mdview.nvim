// tests/client/clickNav.dom.test.ts
// @vitest-environment jsdom
//
// Real-DOM test for installClickNav: a click on a relative link inside the
// container must be intercepted (default prevented, target sent), while
// external links, anchors and modifier-clicks are left to the browser.

import { describe, it, expect, vi } from 'vitest';
import { installClickNav, parseLinkClick } from '../../src/client/render/clickNav';

function setup(html: string) {
  const root = document.createElement('div');
  root.innerHTML = html;
  document.body.appendChild(root);
  const send = vi.fn();
  installClickNav(root, send);
  return { root, send };
}

function clickFirstLink(root: HTMLElement, init: MouseEventInit = {}) {
  const a = root.querySelector('a')!;
  const ev = new window.MouseEvent('click', {
    bubbles: true,
    cancelable: true,
    button: 0,
    ...init,
  });
  a.dispatchEvent(ev);
  return ev;
}

describe('installClickNav (real DOM)', () => {
  it('intercepts a relative link (as the WASM renders it)', () => {
    // exactly what render_markdown emits for [testlink](./docs/PoC.md)
    const { root, send } = setup(
      '<p><a href="./docs/PoC.md" rel="noopener noreferrer">testlink</a></p>',
    );
    const ev = clickFirstLink(root);
    expect(ev.defaultPrevented).toBe(true);
    expect(send).toHaveBeenCalledWith('./docs/PoC.md', 'same');
  });

  it('intercepts when the click lands on a child of the anchor', () => {
    const { root, send } = setup('<a href="sub/x.md"><code>x</code></a>');
    const code = root.querySelector('code')!;
    const ev = new window.MouseEvent('click', { bubbles: true, cancelable: true, button: 0 });
    code.dispatchEvent(ev);
    expect(ev.defaultPrevented).toBe(true);
    expect(send).toHaveBeenCalledWith('sub/x.md', 'same');
  });

  it('leaves external links to the browser', () => {
    const { root, send } = setup('<a href="https://example.com">ext</a>');
    const ev = clickFirstLink(root);
    expect(ev.defaultPrevented).toBe(false);
    expect(send).not.toHaveBeenCalled();
  });

  it('asks for a tab of its own on a ctrl or meta click', () => {
    for (const mod of [{ ctrlKey: true }, { metaKey: true }]) {
      const { root, send } = setup('<a href="other.md">x</a>');
      const ev = clickFirstLink(root, mod);
      expect(ev.defaultPrevented).toBe(true);
      expect(send).toHaveBeenCalledWith('other.md', 'new');
    }
  });

  it('asks for a tab of its own on a middle click', () => {
    const { root, send } = setup('<a href="other.md">x</a>');
    const ev = new window.MouseEvent('auxclick', { bubbles: true, cancelable: true, button: 1 });
    root.querySelector('a')!.dispatchEvent(ev);
    expect(ev.defaultPrevented).toBe(true);
    expect(send).toHaveBeenCalledWith('other.md', 'new');
  });

  it('swaps the two with link_click = new_tab', () => {
    const root = document.createElement('div');
    root.innerHTML = '<a href="other.md">x</a>';
    const send = vi.fn();
    installClickNav(root, send, () => parseLinkClick('new_tab'));
    clickFirstLink(root);
    clickFirstLink(root, { ctrlKey: true });
    expect(send.mock.calls).toEqual([
      ['other.md', 'new'],
      ['other.md', 'same'],
    ]);
  });

  it('leaves shift, alt and right clicks to the browser', () => {
    const { root, send } = setup('<a href="other.md">x</a>');
    clickFirstLink(root, { shiftKey: true });
    clickFirstLink(root, { altKey: true });
    const right = new window.MouseEvent('auxclick', { bubbles: true, cancelable: true, button: 2 });
    root.querySelector('a')!.dispatchEvent(right);
    expect(right.defaultPrevented).toBe(false);
    expect(send).not.toHaveBeenCalled();
  });
});
