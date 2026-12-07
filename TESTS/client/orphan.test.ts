// A tab of an ended session waits for the next one, takes its URL, and gives up
// after the time limit.

import { describe, it, expect, vi, afterEach } from 'vitest';
import { waitForSession } from '../../src/client/render/orphan';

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

  it('retries until a relay is there and shows it the old token', () => {
    vi.useFakeTimers();
    start();
    expect(FakeSocket.all[0].url).toBe('ws://localhost:43219/handoff');
    FakeSocket.all[0].close();
    vi.advanceTimersByTime(500);
    expect(FakeSocket.all).toHaveLength(2);
    FakeSocket.all[1].onopen?.();
    expect(FakeSocket.all[1].sent).toEqual(['old']);
  });

  it('takes the new query once and stops', () => {
    vi.useFakeTimers();
    const { onUrl, onGiveUp } = start();
    FakeSocket.all[0].onmessage?.({ data: 'http://elsewhere/' });
    expect(onUrl).not.toHaveBeenCalled();
    FakeSocket.all[0].onmessage?.({ data: '?key=a&token=new' });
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
