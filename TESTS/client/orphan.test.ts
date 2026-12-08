// A tab of an ended session waits for the next one, takes its URL, and gives up
// after the time limit.

import { describe, it, expect, vi, afterEach } from 'vitest';
import { createCipheriv, createHash, randomBytes } from 'node:crypto';
import { waitForSession } from '../../src/client/render/orphan';

const hash = (text: string) => createHash('sha256').update(text).digest();

/** What the relay sends: base64(nonce, ciphertext, tag). */
function seal(query: string, token: string): string {
  const nonce = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', hash(`key:${token}`), nonce);
  const body = Buffer.concat([cipher.update(query), cipher.final()]);
  return Buffer.concat([nonce, body, cipher.getAuthTag()]).toString('base64');
}

// crypto.subtle answers on the thread pool: fake timers do not drive it.
const settle = () => new Promise<void>(resolve => realTimeout(resolve, 50));
const realTimeout = globalThis.setTimeout;

class FakeSocket {
  static all: FakeSocket[] = [];
  sent: string[] = [];
  onopen: (() => void) | null = null;
  onmessage: ((ev: { data: string }) => void) | null = null;
  onclose: (() => void) | null = null;
  onerror: (() => void) | null = null;
  constructor(public url: string) {
    FakeSocket.all.push(this);
  }
  send(data: string) {
    this.sent.push(data);
  }
  close() {
    this.onclose?.();
  }
}

function start(giveUpMs = 10_000) {
  FakeSocket.all = [];
  const onUrl = vi.fn();
  const onGiveUp = vi.fn();
  waitForSession({
    host: 'localhost:43219',
    token: 'old',
    onUrl,
    onGiveUp,
    giveUpMs,
    createSocket: url => new FakeSocket(url) as unknown as WebSocket,
  });
  return { onUrl, onGiveUp };
}

describe('waitForSession', () => {
  afterEach(() => vi.useRealTimers());

  it('retries until a relay is there and never shows it the old token', async () => {
    vi.useFakeTimers();
    start();
    expect(FakeSocket.all[0].url).toBe('ws://localhost:43219/handoff');
    FakeSocket.all[0].close();
    vi.advanceTimersByTime(500);
    expect(FakeSocket.all).toHaveLength(2);
    FakeSocket.all[1].onopen?.();
    await settle();
    expect(FakeSocket.all[1].sent).toEqual([hash('id:old').toString('hex')]);
  });

  it('takes the new query once and stops, and nothing it cannot decrypt', async () => {
    vi.useFakeTimers();
    const { onUrl, onGiveUp } = start();
    FakeSocket.all[0].onmessage?.({ data: '?key=a&token=planted' });
    FakeSocket.all[0].onmessage?.({ data: seal('?key=a&token=other', 'another') });
    FakeSocket.all[0].onmessage?.({ data: seal('http://elsewhere/', 'old') });
    await settle();
    expect(onUrl).not.toHaveBeenCalled();
    FakeSocket.all[0].onmessage?.({ data: seal('?key=a&token=new', 'old') });
    await settle();
    expect(onUrl).toHaveBeenCalledWith('?key=a&token=new');
    vi.advanceTimersByTime(60_000);
    expect(FakeSocket.all).toHaveLength(1);
    expect(onGiveUp).not.toHaveBeenCalled();
  });

  it('gives up after the time limit', () => {
    vi.useFakeTimers();
    const { onGiveUp } = start(2_000);
    vi.advanceTimersByTime(2_000);
    expect(onGiveUp).toHaveBeenCalledOnce();
    vi.advanceTimersByTime(10_000);
    expect(FakeSocket.all).toHaveLength(1);
  });
});
