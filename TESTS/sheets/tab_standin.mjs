// TESTS/sheets/tab_standin.mjs -- a stand-in for a preview tab, for the test sheets that need one: it joins a room of
// the relay over /ws as the page does (with the Origin the relay accepts) and prints one JSON line per message it
// gets, `{ "kind": <first byte of a prefixed message, or "content">, "bytes": <length>, "tail": <last 40 characters> }`
// (and `"text"`, the whole message, when it is at most 4 KiB),
// until it is killed or the relay closes. No browser, no page: what reaches a tab, as bytes.
//   node TESTS/sheets/tab_standin.mjs <port> <token> <room key>
import { randomBytes } from 'node:crypto';
import http from 'node:http';

const [port, token, key] = process.argv.slice(2);
if (!port || !token || !key) {
  console.error('usage: node tab_standin.mjs <port> <token> <room key>');
  process.exit(2);
}

const path = `/ws?token=${encodeURIComponent(token)}&key=${encodeURIComponent(key)}`;
const req = http.get({
  host: '127.0.0.1',
  port: Number(port),
  path,
  headers: {
    Connection: 'Upgrade',
    Upgrade: 'websocket',
    'Sec-WebSocket-Version': '13',
    'Sec-WebSocket-Key': randomBytes(16).toString('base64'),
    Origin: `http://127.0.0.1:${port}`,
  },
});
req.on('response', (res) => {
  console.error(`no upgrade: HTTP ${res.statusCode}`);
  process.exit(1);
});
req.on('error', (err) => {
  console.error(String(err));
  process.exit(1);
});

req.on('upgrade', (_res, socket, head) => {
  let buf = head;
  let parts = [];
  const say = (payload) => {
    const first = payload.length > 0 ? payload[0] : -1;
    const prefixed = first >= 1 && first <= 8;
    const text = payload.subarray(prefixed ? 1 : 0).toString('utf8');
    // A small message (a control message: spotlight, scroll ping) comes whole as `text`; a document only by its tail.
    const msg = { kind: prefixed ? first : 'content', bytes: payload.length, tail: text.slice(-40) };
    if (payload.length <= 4096) msg.text = text;
    console.log(JSON.stringify(msg));
  };
  const parse = () => {
    for (;;) {
      if (buf.length < 2) return;
      const fin = (buf[0] & 0x80) !== 0;
      const op = buf[0] & 0x0f;
      let len = buf[1] & 0x7f;
      let at = 2;
      if (len === 126) {
        if (buf.length < 4) return;
        len = buf.readUInt16BE(2);
        at = 4;
      } else if (len === 127) {
        if (buf.length < 10) return;
        len = Number(buf.readBigUInt64BE(2));
        at = 10;
      }
      if (buf.length < at + len) return;
      const payload = buf.subarray(at, at + len);
      buf = buf.subarray(at + len);
      if (op === 0x8) process.exit(0);
      if (op === 0x9 || op === 0xa) continue;
      parts.push(payload);
      if (fin) {
        say(Buffer.concat(parts));
        parts = [];
      }
    }
  };
  socket.on('data', (chunk) => {
    buf = Buffer.concat([buf, chunk]);
    parse();
  });
  socket.on('close', () => process.exit(0));
  parse();
});
