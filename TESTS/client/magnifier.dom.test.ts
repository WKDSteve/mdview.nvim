// @vitest-environment jsdom
//
// The magnifier overlay marks the block under the Neovim cursor, follows the
// cursor and re-renders, and leaves nothing behind when switched off.

import { describe, it, expect, beforeEach } from 'vitest';
import {
  initOverlays,
  setOverlay,
  notifyCursor,
  notifyRender,
  resetOverlays,
} from '../../src/client/render/overlays';

const DOC =
  '<h1 data-sourcepos="1:1-1:7">Title</h1>' +
  '<ul data-sourcepos="3:1-5:6"><li data-sourcepos="3:1-5:6">outer' +
  '<ul data-sourcepos="4:3-5:6"><li data-sourcepos="4:3-5:6">inner</li></ul></li></ul>' +
  '<p data-sourcepos="7:1-8:4">text</p>';

let root: HTMLElement;
const magnified = () => Array.from(root.querySelectorAll('.mdview-magnified'));

beforeEach(() => {
  resetOverlays();
  document.body.innerHTML = '';
  root = document.createElement('div');
  root.innerHTML = DOC;
  document.body.appendChild(root);
  initOverlays(root);
});

describe('magnifier overlay', () => {
  it('follows the cursor, one block at a time, the innermost one', () => {
    setOverlay('magnifier', true);
    notifyCursor(8, 0);
    expect(magnified().map(el => el.textContent)).toEqual(['text']);
    notifyCursor(5, 0);
    expect(magnified().map(el => el.textContent)).toEqual(['inner']);
    notifyCursor(2, 0);
    expect(magnified()).toEqual([]);
  });

  it('comes back after a re-render', () => {
    setOverlay('magnifier', true);
    notifyCursor(1, 0);
    root.innerHTML = DOC;
    notifyRender();
    expect(magnified().map(el => el.tagName)).toEqual(['H1']);
  });

  it('starts at the cursor when switched on later, and off removes every trace', () => {
    notifyCursor(7, 0);
    setOverlay('magnifier', true);
    expect(magnified()).toHaveLength(1);
    setOverlay('magnifier', false);
    expect(magnified()).toEqual([]);
    notifyCursor(1, 0);
    expect(magnified()).toEqual([]);
  });
});
