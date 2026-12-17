// @vitest-environment jsdom
import { afterEach, beforeEach, describe, it, expect, vi } from 'vitest';
import { initToast, showToast } from '../../src/client/render/toast';

describe('showToast', () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.runAllTimers();
    vi.useRealTimers();
    document.body.innerHTML = '';
  });

  it('is one persistent live region whose text is replaced', () => {
    showToast('first');
    showToast('second');
    const all = document.querySelectorAll('.mdview-toast');
    expect(all).toHaveLength(1);
    expect(all[0].textContent).toBe('second');
    expect(all[0].getAttribute('role')).toBe('status');
    expect(all[0].classList.contains('mdview-toast-on')).toBe(true);
  });

  it('colors a message by its kind, one at a time; the default is an error', () => {
    const el = () => document.querySelector('.mdview-toast')!;
    showToast('closed', document, 'ok');
    expect(el().classList.contains('mdview-toast-ok')).toBe(true);
    showToast('careful', document, 'warn');
    expect(el().classList.contains('mdview-toast-warn')).toBe(true);
    expect(el().classList.contains('mdview-toast-ok')).toBe(false);
    showToast('failed');
    for (const kind of ['ok', 'info', 'warn']) {
      expect(el().classList.contains(`mdview-toast-${kind}`)).toBe(false);
    }
    expect(el().classList.contains('mdview-toast-error')).toBe(true);
  });

  it('shows a button that acts once, and drops it with the next message', () => {
    const onClick = vi.fn();
    showToast('busy', document, 'warn', { label: 'Escape to Normal mode', onClick });
    const el = document.querySelector('.mdview-toast')!;
    const button = el.querySelector<HTMLButtonElement>('button.mdview-toast-action')!;
    expect(button.textContent).toBe('Escape to Normal mode');
    expect(el.classList.contains('mdview-toast-actionable')).toBe(true);
    button.click();
    button.click();
    expect(onClick).toHaveBeenCalledTimes(1);
    expect(button.disabled).toBe(true);
    showToast('next');
    expect(el.querySelector('button')).toBeNull();
    expect(el.classList.contains('mdview-toast-actionable')).toBe(false);
  });

  it('keeps a message with a button longer than a plain one', () => {
    showToast('busy', document, 'warn', { label: 'Go', onClick: () => {} });
    vi.advanceTimersByTime(4100);
    const el = document.querySelector('.mdview-toast')!;
    expect(el.classList.contains('mdview-toast-on')).toBe(true);
    vi.advanceTimersByTime(9000);
    expect(el.classList.contains('mdview-toast-on')).toBe(false);
  });

  it('shows text, never markup, and caps its length', () => {
    showToast('<img src=x onerror=alert(1)>' + 'x'.repeat(500));
    const el = document.querySelector('.mdview-toast')!;
    expect(el.querySelector('img')).toBeNull();
    expect(el.textContent!.length).toBeLessThanOrEqual(200);
  });

  it('empties and hides itself after a few seconds', () => {
    showToast('gone soon');
    vi.advanceTimersByTime(4100);
    const el = document.querySelector('.mdview-toast')!;
    expect(el.textContent).toBe('');
    expect(el.classList.contains('mdview-toast-on')).toBe(false);
  });
});

describe('initToast', () => {
  it('creates the empty live region once, before any message', () => {
    initToast();
    initToast();
    const all = document.querySelectorAll('.mdview-toast');
    expect(all).toHaveLength(1);
    expect(all[0].textContent).toBe('');
    expect(all[0].getAttribute('aria-live')).toBe('polite');
    showToast('hello');
    expect(document.querySelectorAll('.mdview-toast')).toHaveLength(1);
    expect(all[0].textContent).toBe('hello');
  });
});
