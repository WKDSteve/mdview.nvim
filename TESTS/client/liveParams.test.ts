// TESTS/client/liveParams.test.ts
// What a control message changed after the page was opened survives a reload of
// the same session, and only of that one.

import { describe, expect, it } from 'vitest';
import { applyLiveParams, writeLiveParam } from '../../src/client/render/liveParams';

function memory() {
  const map = new Map<string, string>();
  return {
    getItem: (k: string) => map.get(k) ?? null,
    setItem: (k: string, v: string) => void map.set(k, v),
  };
}

const url = (token = 't') =>
  new URLSearchParams({ token, key: 'a.md', theme: 'github', hl: 'hljs' });

describe('live parameters', () => {
  it('replaces what the URL says with the latest choice', () => {
    const storage = memory();
    writeLiveParam('t', 'a.md', 'theme', 'plain', storage);
    writeLiveParam('t', 'a.md', 'theme', 'catppuccin', storage);
    writeLiveParam('t', 'a.md', 'sync', '0', storage);
    const params = url();
    applyLiveParams(params, storage);
    expect(params.get('theme')).toBe('catppuccin');
    expect(params.get('sync')).toBe('0');
    expect(params.get('hl')).toBe('hljs');
  });

  it('does not obey the choice of an older session', () => {
    const storage = memory();
    writeLiveParam('old', 'a.md', 'theme', 'plain', storage);
    const params = url();
    applyLiveParams(params, storage);
    expect(params.get('theme')).toBe('github');
  });

  it('ignores broken or missing storage and names it does not know', () => {
    const params = url();
    applyLiveParams(params, null);
    applyLiveParams(params, { getItem: () => '{', setItem: () => {} });
    applyLiveParams(params, {
      getItem: () => JSON.stringify({ token: 't', params: { key: 'b.md', theme: 3 } }),
      setItem: () => {},
    });
    expect(params.toString()).toBe(url().toString());
  });
});
