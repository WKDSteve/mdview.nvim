// TESTS/browser/relay.check.mjs -- the helper that starts the relay of a browser script. `node --test`, no browser,
// no built relay.
import assert from 'node:assert/strict';
import { createServer } from 'node:net';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import { startRelay } from './relay.mjs';

const fake = fileURLToPath(new URL('./fake-relay.mjs', import.meta.url));
const listen = () =>
  new Promise(resolve => {
    const server = createServer().listen(0, '127.0.0.1', () => resolve(server));
  });
const freePort = async () => {
  const server = await listen();
  const { port } = server.address();
  await new Promise(resolve => server.close(resolve));
  return port;
};
// The fake is a script: node gets it first, the port after it.
const relayOf = (ports, flags = [], more = {}) =>
  startRelay({
    name: 'some.e2e',
    exe: process.execPath,
    args: flags,
    script: fake,
    nextPort: () => ports.shift(),
    ...more,
  });

test('a taken port is tried again with another one', async () => {
  const busy = await listen();
  try {
    const free = await freePort();
    const relay = await relayOf([busy.address().port, free]);
    assert.equal(relay.port, free);
    assert.equal(await (await fetch(`${relay.base}/health`)).text(), 'ok');
    relay.kill();
  } finally {
    busy.close();
  }
});

test('only so many tries, and the last one is told', async () => {
  const busy = await listen();
  try {
    const { port } = busy.address();
    await assert.rejects(relayOf([port, port], [], { tries: 2 }), e => {
      assert.match(
        e.message,
        new RegExp(`some\\.e2e: the relay on port ${port} ended at start .*try 2 of 2`),
      );
      assert.match(e.message, /EADDRINUSE/);
      return true;
    });
  } finally {
    busy.close();
  }
});

test('any other end at the start is told at once, with what the relay said', async () => {
  const port = await freePort();
  await assert.rejects(
    relayOf([port], ['--stop']),
    /try 1 of 5\); it said:\nserver error: no web root/,
  );
});

test('a relay that never announces itself is told after the wait', async () => {
  const port = await freePort();
  await assert.rejects(
    relayOf([port], ['--silent'], { timeoutMs: 1500 }),
    /was not up after 1500 ms/,
  );
});
