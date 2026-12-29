// @vitest-environment jsdom
// The right-click menu of the bars and of the file dialog: which entries it
// has and which href each one sends.

import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { installBarMenu, doHref, fileDoHref } from '../../src/client/render/barMenu';
import { applyGroups } from '../../src/client/render/tabBar';

const BUF = (id: number, name: string) => ({ id, name, current: false, modified: false });
const sent: string[] = [];
let remove: () => void = () => {};
let answer: string | null = null;

function rightClick(el: Element): MouseEvent {
  const event = new MouseEvent('contextmenu', {
    bubbles: true,
    cancelable: true,
    button: 2,
    clientX: 10,
    clientY: 10,
  });
  el.dispatchEvent(event);
  return event;
}

const labels = (): string[] =>
  [...document.querySelectorAll('#mdview-bar-menu button')].map(b => b.textContent ?? '');
const pick = (label: string): void => {
  [...document.querySelectorAll<HTMLButtonElement>('#mdview-bar-menu button')]
    .find(b => b.textContent === label)!
    .click();
};
const chip = (buf: number): Element =>
  document.querySelector(`#mdview-groupbar .mdview-bufitem[data-buf="${buf}"] button`)!;

beforeEach(() => {
  sent.length = 0;
  answer = null;
  applyGroups(
    [{ id: 3, nr: 1, current: true, buffers: [BUF(1, 'a.md'), BUF(2, 'b.md'), BUF(4, 'c.md')] }],
    () => {},
  );
  remove = installBarMenu({ send: href => sent.push(href), ask: () => answer });
});

afterEach(() => {
  remove();
  document.body.innerHTML = '';
});

describe('the menu of a buffer', () => {
  it('replaces the browser menu and sends the action with buffer and tab', () => {
    expect(rightClick(chip(2)).defaultPrevented).toBe(true);
    expect(labels()).toContain('Close to the left');
    expect(labels()).toContain('Sort by name');
    pick('Copy absolute path');
    expect(sent).toEqual([doHref('copy-abs', 2, 3)]);
    expect(document.getElementById('mdview-bar-menu')).toBeNull();
  });

  it('leaves out what a row end cannot do', () => {
    rightClick(chip(1));
    expect(labels()).not.toContain('Move left');
    expect(labels()).not.toContain('Close to the left');
    expect(labels()).toContain('Move right');
  });

  it('moves with the href of the bars', () => {
    rightClick(chip(1));
    pick('Move right');
    rightClick(chip(2));
    pick('Move to end');
    expect(sent).toEqual(['mdview-tab:move:1:4:3', 'mdview-tab:move:2:0:3']);
  });

  it('asks for the new name and sends it encoded, or nothing', () => {
    rightClick(chip(2));
    pick('Rename file…');
    expect(sent).toEqual([]);
    answer = 'n e.md';
    rightClick(chip(2));
    pick('Rename file…');
    expect(sent).toEqual([`${doHref('rename', 2, 3)}:n%20e.md`]);
  });

  it('keeps the browser menu for Shift and for other places', () => {
    const shift = new MouseEvent('contextmenu', {
      bubbles: true,
      cancelable: true,
      button: 2,
      shiftKey: true,
    });
    chip(1).dispatchEvent(shift);
    expect(shift.defaultPrevented).toBe(false);
    expect(rightClick(document.body).defaultPrevented).toBe(false);
  });

  it('closes on Escape and on a press outside', () => {
    rightClick(chip(1));
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    expect(document.getElementById('mdview-bar-menu')).toBeNull();
    rightClick(chip(1));
    document.body.dispatchEvent(new MouseEvent('pointerdown', { bubbles: true }));
    expect(document.getElementById('mdview-bar-menu')).toBeNull();
  });
});

describe('the menu of a file of the dialog', () => {
  it('opens and copies by path, inside the dialog', () => {
    document.body.insertAdjacentHTML(
      'beforeend',
      '<dialog id="mdview-filepicker"><ul class="mdview-filepicker-list"><li>' +
        '<button type="button" data-path="sub/a b.md">a b.md</button></li></ul></dialog>',
    );
    const file = document.querySelector('button[data-path]')!;
    rightClick(file);
    expect(document.getElementById('mdview-bar-menu')!.closest('dialog')).not.toBeNull();
    pick('Open in split');
    rightClick(file);
    pick('Copy relative path');
    expect(sent).toEqual([
      'mdview-tab:open:sub%2Fa%20b.md:split',
      fileDoHref('copy-rel', 'sub/a b.md'),
    ]);
  });
});
