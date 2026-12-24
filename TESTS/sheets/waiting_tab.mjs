// TESTS/sheets/waiting_tab.mjs -- a stand-in for the tab a preview left open when its session ended: it waits at
// /handoff as src/client's waitForSession does (it says the hash of its old token, never the token) until the next
// session hands it a URL, prints that as `{ "query": "?key=…" }` and ends. While no relay listens it tries again;
// `{ "waiting": true }` says that it runs.
//   node TESTS/sheets/waiting_tab.mjs <port> <token of the ended session>
import { createDecipheriv, createHash, randomBytes } from 'node:crypto';
import http from 'node:http';

const [port, token] = process.argv.slice(2);
if (!port || !token) {
  console.error('usage: node waiting_tab.mjs <port> <token>');
  process.exit(2);
}
const sha256 = (text) => createHash('sha256').update(text).digest();

function open(sealed) {
  const raw = Buffer.from(sealed, 'base64');
  const decipher = createDecipheriv('aes-256-gcm', sha256(`key:${token}`), raw.subarray(0, 12));
  decipher.setAuthTag(raw.subarray(-16));
  return Buffer.concat([decipher.update(raw.subarray(12, -16)), decipher.final()]).toString('utf8');
}

function attempt() {
  let ended = false;
  const again = () => {
    if (!ended) setTimeout(attempt, 100);
    ended = true;
  };
  const req = http.get({
    host: '127.0.0.1',
    port: Number(port),
    path: '/handoff',
    headers: {
      Connection: 'Upgrade',
      Upgrade: 'websocket',
      'Sec-WebSocket-Version': '13',
      'Sec-WebSocket-Key': randomBytes(16).toString('base64'),
      Origin: `http://localhost:${port}`,
    },
  });
  req.on('response', (res) => {
    res.resume();
    again();
  });
  req.on('error', again);
  req.on('upgrade', (_res, socket, head) => {
    const id = Buffer.from(sha256(`id:${token}`).toString('hex'));
    const mask = randomBytes(4);
    socket.write(Buffer.concat([Buffer.from([0x81, 0x80 | id.length]), mask, id.map((b, i) => b ^ mask[i % 4])]));
    let buf = head;
    const parse = () => {
      if (buf.length < 4 || buf[0] !== 0x81) return;
      const long = buf[1] === 126;
      const at = long ? 4 : 2;
      const len = long ? buf.readUInt16BE(2) : buf[1];
      if (buf.length < at + len) return;
      console.log(JSON.stringify({ query: open(buf.subarray(at, at + len).toString('utf8')) }));
      process.exit(0);
    };
    socket.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      parse();
    });
    socket.on('error', again);
    socket.on('close', again);
    parse();
  });
}
console.log(JSON.stringify({ waiting: true }));
attempt();
