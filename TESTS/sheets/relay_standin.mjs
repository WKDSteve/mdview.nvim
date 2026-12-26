// TESTS/sheets/relay_standin.mjs -- a stand-in for the relay (native/server), for the test sheets on a machine without
// a built one, and for the failures a real relay does not have on demand. It speaks the relay's HTTP and WebSocket
// protocol as far as Neovim and the tab stand-in use it, in memory, on 127.0.0.1 only. Node's own modules, no package.
//
// It proves something about Neovim's side, nothing about the relay. What keeps it from drifting away:
// TESTS/nvim/relay_standin_spec.lua reads the routes, methods and the token check out of the Go sources and compares
// them with relay_routes.json (which this file enforces), and sends one list of requests to the stand-in and, where it
// is built, to the real relay, expecting the same status codes from both.
//
// Not done here: --watch, /asset, /preview and WebTransport.
//   node relay_standin.mjs [--standin=<mode>] <the arguments of mdview-server>
// Modes: `silent` (listens and prints its port, but answers no request), `exit` (ends at once with code 1).
import { createCipheriv, createHash, randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import path from 'node:path';

const args = { port: '43219', token: '', 'web-root': 'dist/client', 'discovery-file': '', 'idle-timeout': '30' };
let mode = '';
let shared = false;
let webtransport = false;
const argv = process.argv.slice(2);
while (argv.length > 0) {
  const arg = argv.shift();
  if (arg.startsWith('--standin=')) mode = arg.slice('--standin='.length);
  else if (arg === '--webtransport') webtransport = true;
  else if (arg === '--shared') shared = true;
  else if (arg.startsWith('--') && arg.slice(2) in args) args[arg.slice(2)] = argv.shift() ?? '';
  else fail(`the stand-in relay does not know ${arg}`, 2);
}

function fail(message, code = 1) {
  console.error(message);
  process.exit(code);
}
if (mode === 'exit') fail('server error: the stand-in relay ends at once (--standin=exit)');
if (args.token === '') fail('--token is required: the Lua caller must generate and pass a session token');

const ROUTES = JSON.parse(readFileSync(new URL('./relay_routes.json', import.meta.url), 'utf8'));
const MB = 1 << 20;
const KB = 1 << 10;

// ---- rooms (internal/relay/registry.go) ----
let seq = 0;
const rooms = new Map(); // key -> Map(socket -> join number)
const last = new Map();
const docs = new Map();
const spans = new Map();
let spotlight = null;

function frame(payload) {
  const n = payload.length;
  let head;
  if (n < 126) head = Buffer.from([0x81, n]);
  else if (n < 65536) {
    head = Buffer.from([0x81, 126, 0, 0]);
    head.writeUInt16BE(n, 2);
  } else {
    head = Buffer.alloc(10);
    head[0] = 0x81;
    head[1] = 127;
    head.writeBigUInt64BE(BigInt(n), 2);
  }
  return Buffer.concat([head, payload]);
}
const members = (key) => [...(rooms.get(key) ?? new Map())];
const everyone = () => [...rooms.keys()].flatMap(members);
const send = (targets, payload) => targets.forEach(([socket]) => socket.write(frame(payload)));
const tagged = (byte, body) => Buffer.concat([Buffer.from([byte]), body]);

// ---- the instances of a shared relay (shared.go, internal/relay/clients.go) ----
const seen = new Map(); // client -> when it was last heard, in ms
const owners = new Map(); // room -> client
let ever = false;
function drop(client) {
  seen.delete(client);
  [...owners].forEach(([room, owner]) => owner === client && owners.delete(room));
}
// withClients: a request that names an instance is its heartbeat, a pushed document makes it the owner of the room, and
// it only gets the write-backs of rooms no other instance owns. Answers that filter.
function touch(method, pathname, q) {
  const client = q.get('client') ?? '';
  if (!shared || client === '' || Buffer.byteLength(client) > 128 || q.get('token') !== args.token) return () => true;
  seen.set(client, Date.now());
  ever = true;
  if (method === 'POST' && ['/update', '/doc'].includes(pathname) && q.get('key')) owners.set(q.get('key'), client);
  return (key) => !owners.has(key) || owners.get(key) === client;
}

// ---- what the page sent and Neovim fetches (internal/relay/{nav,toggle,field,edit}.go: at most 256 entries) ----
const queues = { nav: [], toggle: [], field: [], edit: [] };
const box = { scrollback: null, cursor: null };
const push = (name, item) => {
  queues[name].push(item);
  if (queues[name].length > 256) queues[name].shift();
};
// Go encodes a nil slice as null.
const drain = (name, mine) => {
  const items = queues[name].filter((item) => mine(item.key));
  queues[name] = queues[name].filter((item) => !mine(item.key));
  return items.length > 0 ? items : null;
};
const take = (name, mine) => {
  const hint = box[name];
  if (hint && !mine(hint.key)) return null;
  box[name] = null;
  return hint;
};

// ---- handlers: (request) => answer. A thrown Refusal is http.Error. ----
class Refusal extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}
const refuse = (status, message) => {
  throw new Refusal(status, message);
};
const roomOf = ({ q }) => q.get('key') || refuse(400, 'missing key');
// io.LimitReader(n): a longer body is cut. LimitReader(n+1) and a length check: it is refused.
const cut = (body, limit) => body.subarray(0, limit);
const atMost = (body, limit, message) => (body.length > limit ? refuse(413, message) : body);
const withDoc = (item, doc) => (doc ? { ...item, doc } : item);
const integer = (v) => Number.isInteger(v);
function json(body, message) {
  try {
    const value = JSON.parse(body.toString('utf8'));
    if (value && typeof value === 'object') return value;
  } catch {
    // answered below
  }
  return refuse(400, message);
}
function writeBack(req) {
  const key = roomOf(req);
  const doc = req.q.get('doc') ?? '';
  if (Buffer.byteLength(key) > 8192 || Buffer.byteLength(doc) > 8192) refuse(400, 'key or doc too long');
  return { key, doc };
}

// `?wait=` (events.go): the answer is held while there is nothing and a tab is connected. A POST to a queue rings.
const QUEUE_ROUTES = ['/nav', '/toggle', '/field', '/edit', '/scrollback', '/cursor'];
const bells = new Set();
function hold(read, wait, response) {
  return new Promise((resolve) => {
    let timer;
    let check;
    const end = (value) => {
      clearTimeout(timer);
      bells.delete(check);
      resolve(value);
    };
    check = (last) => {
      const body = { ...read(), waited: true };
      const { tabs, waited, ...queues } = body;
      if (last || tabs === 0 || Object.values(queues).some((q) => q !== null)) end(body);
    };
    // nothing is drained for a caller that left
    response.on('close', () => end(undefined));
    bells.add(check);
    timer = setTimeout(() => check(true), wait);
    check(false);
  });
}

const HANDLERS = {
  '/health': () => ({ text: 'ok' }),
  '/update': (req) => {
    const key = roomOf(req);
    const body = cut(req.body, 32 * MB);
    last.set(key, body);
    send(members(key), body);
  },
  '/scroll': (req) => send(members(roomOf(req)), tagged(1, cut(req.body, 256))),
  '/doc': (req) => {
    const key = roomOf(req);
    docs.set(key, tagged(4, cut(req.body, 8 * KB)));
    send(members(key), docs.get(key));
  },
  '/control': (req) => {
    const key = roomOf(req);
    const body = tagged(5, atMost(req.body, readLimit('maxControlBodyBytes'), 'payload too large'));
    const after = req.q.get('after') || '0';
    if (!/^\d+$/.test(after)) refuse(400, 'bad after');
    const reached = members(key)
      .filter(([, n]) => n > Number(after))
      .sort((a, b) => a[1] - b[1]);
    send(reached, body);
    return { json: { tabs: reached.map(([, n]) => n) } };
  },
  '/diff': (req) => send(members(roomOf(req)), cut(req.body, 32 * MB)),
  '/spans': (req) => {
    const key = roomOf(req);
    spans.set(key, tagged(6, cut(req.body, 32 * MB)));
    send(members(key), spans.get(key));
  },
  '/spotlight': (req) => {
    spotlight = tagged(7, atMost(req.body, 256 * KB, 'payload too large'));
    send(everyone(), spotlight);
  },
  '/keys': (req) => send(everyone(), tagged(8, atMost(req.body, 4 * KB, 'payload too large'))),
  '/close': () => send(everyone(), Buffer.from([2])),
  '/nav': (req) => {
    if (req.method === 'GET') return { json: drain('nav', req.mine) };
    const key = roomOf(req);
    const href = cut(req.body, 4 * KB).toString('utf8').trim();
    if (href === '') refuse(400, 'missing href');
    push('nav', req.q.get('intent') === 'new' ? { key, href, intent: 'new' } : { key, href });
  },
  '/toggle': (req) => {
    if (req.method === 'GET') return { json: drain('toggle', req.mine) };
    const { key, doc } = writeBack(req);
    const m = cut(req.body, 32).toString('utf8').trim().match(/^\+?(\d+):([01])$/);
    if (!m || Number(m[1]) < 1) refuse(400, 'invalid toggle payload');
    const item = withDoc({ key, line: Number(m[1]), checked: m[2] === '1' }, doc);
    const expected = req.q.get('expected') ?? '';
    if (expected !== '' && Buffer.byteLength(expected) <= 2048) item.expected = expected;
    push('toggle', item);
  },
  '/field': (req) => {
    if (req.method === 'GET') return { json: drain('field', req.mine) };
    const { key, doc } = writeBack(req);
    const { name, value = '' } = json(cut(req.body, 64 * KB), 'invalid field payload');
    if (typeof name !== 'string' || name === '' || typeof value !== 'string') refuse(400, 'invalid field payload');
    push('field', withDoc({ key, name, value }, doc));
  },
  '/edit': (req) => {
    if (req.method === 'GET') return { json: drain('edit', req.mine) };
    const { key, doc } = writeBack(req);
    const body = json(atMost(req.body, 256 * KB, 'edit too large'), 'invalid edit payload');
    const { start, end, expected = '', text = '' } = body;
    if (!integer(start) || !integer(end) || start < 1 || end < start) refuse(400, 'invalid edit payload');
    if (typeof expected !== 'string' || typeof text !== 'string') refuse(400, 'invalid edit payload');
    push('edit', withDoc({ key, start, end, expected, text }, doc));
  },
  '/scrollback': (req) => {
    if (req.method === 'GET') return { json: take('scrollback', req.mine) };
    const key = roomOf(req);
    const text = cut(req.body, 64).toString('utf8').trim();
    if (!/^[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?$/i.test(text)) refuse(400, 'invalid ratio');
    box.scrollback = { key, ratio: Math.min(1, Math.max(0, Number(text))) };
  },
  '/cursor': (req) => {
    const { key, doc } = writeBack(req);
    const { line = 0, col = 0 } = json(cut(req.body, 64), 'invalid cursor payload');
    if (!integer(line) || !integer(col) || line < 1 || col < 0) refuse(400, 'invalid cursor payload');
    box.cursor = withDoc({ key, line, col }, doc);
  },
  '/events': (req) => {
    const read = () => ({
      nav: drain('nav', req.mine),
      toggle: drain('toggle', req.mine),
      field: drain('field', req.mine),
      edit: drain('edit', req.mine),
      scrollback: take('scrollback', req.mine),
      cursor: take('cursor', req.mine),
      tabs: [...rooms.values()].reduce((n, m) => n + m.size, 0),
    });
    const wait = Math.min(Number(req.q.get('wait')) || 0, 25000);
    return wait > 0 ? { held: hold(read, wait, req.response) } : { json: read() };
  },
  '/clientlog': (req) => {
    console.log(`[client] ${cut(req.body, 8 * KB).toString('utf8').replace(/[\r\n]/g, ' ')}`);
  },
  '/ws': (req) => {
    roomOf(req);
    refuse(426, 'a WebSocket upgrade is needed');
  },
  '/handoff': (req) => {
    if (req.method === 'GET') refuse(426, 'a WebSocket upgrade is needed');
    const url = req.q.get('url') ?? '';
    if (!url.startsWith('?')) refuse(400, 'url must be a query string');
    const pairs = (req.q.get('accept') ?? '').split(',').map((pair) => pair.split('.'));
    const accept = new Map(pairs.filter(([id, key]) => id.length === 64 && /^[0-9a-f]{64}$/i.test(key ?? '')));
    return { json: { taken: claim(accept, url) } };
  },
  '/attach': () => {
    const open = [...rooms].filter(([, m]) => m.size > 0);
    const tabSeq = Object.fromEntries(open.map(([key, m]) => [key, Math.max(...m.values())]));
    const tabs = open.map(([key]) => key).sort();
    const status = { protocol: 1, shared, clients: seen.size, owners: Object.fromEntries(owners) };
    return { json: { ...status, tabs, tabSeq, pictures: true } };
  },
  '/detach': (req) => {
    drop(req.q.get('client') ?? '');
    return { json: { clients: seen.size } };
  },
};

// ---- tabs of an ended session (handoff.go): the newest one of an accepted session gets the URL, sealed ----
const waiting = []; // { id, socket }
function claim(accept, url) {
  for (let i = waiting.length - 1; i >= 0; i -= 1) {
    const { id, socket } = waiting[i];
    if (accept.has(id)) {
      waiting.splice(i, 1);
      const nonce = randomBytes(12);
      const cipher = createCipheriv('aes-256-gcm', Buffer.from(accept.get(id), 'hex'), nonce);
      const sealed = Buffer.concat([nonce, cipher.update(url, 'utf8'), cipher.final(), cipher.getAuthTag()]);
      socket.write(frame(Buffer.from(sealed.toString('base64'))));
      socket.end(Buffer.from([0x88, 0]));
      return true;
    }
  }
  return false;
}
// The tab says who it is in one masked text frame: the 64 hex digits of its id.
function waitForHello(socket) {
  let buf = Buffer.alloc(0);
  let tab = null;
  const forget = () => tab && waiting.includes(tab) && waiting.splice(waiting.indexOf(tab), 1);
  socket.on('data', (chunk) => {
    if (tab) return;
    buf = Buffer.concat([buf, chunk]);
    if (buf.length < 70) return;
    const mask = buf.subarray(2, 6);
    const id = Buffer.from(buf.subarray(6, 70).map((b, i) => b ^ mask[i % 4])).toString('utf8');
    if (buf[0] !== 0x81 || buf[1] !== (0x80 | 64)) {
      socket.end();
      return;
    }
    tab = { id, socket };
    if (waiting.length >= 16) waiting.shift().socket.end();
    waiting.push(tab);
  });
  socket.on('error', forget);
  socket.on('close', forget);
}

// The bound of /control is the one the sources name, so a change there is a change here.
function readLimit(name) {
  const source = readFileSync(new URL('../../native/server/main.go', import.meta.url), 'utf8');
  const m = source.match(new RegExp(`const ${name} = (\\d+)(?: << (\\d+))?`));
  if (!m) fail(`native/server/main.go has no const ${name}`);
  return Number(m[1]) * 2 ** Number(m[2] ?? 0);
}

// IsAllowedOrigin (internal/relay/auth.go)
function fromPage(origin) {
  const { port } = server.address();
  return [`http://localhost:${port}`, `http://127.0.0.1:${port}`].includes(origin);
}

function answer(req, pathname) {
  const route = ROUTES[pathname];
  if (route.standin === false) refuse(501, `the stand-in relay does not serve ${pathname}`);
  // A tab's own connections are held to their Origin before anything else.
  if ((pathname === '/ws' || (pathname === '/handoff' && req.method === 'GET')) && !fromPage(req.origin)) {
    refuse(403, 'forbidden origin');
  }
  const method = () => {
    if (route.methods.length > 0 && !route.methods.includes(req.method)) refuse(405, 'method not allowed');
  };
  const token = () => {
    if (route.token && req.q.get('token') !== args.token) {
      // GET /handoff is a tab without a token: it is refused by its Origin, not here.
      if (!(pathname === '/handoff' && req.method === 'GET')) refuse(403, 'forbidden');
    }
  };
  (route.first === 'token' ? [token, method] : [method, token]).forEach((check) => check());
  return HANDLERS[pathname](req);
}

const server = http.createServer((request, response) => {
  if (mode === 'silent') return;
  const chunks = [];
  request.on('data', (chunk) => chunks.push(chunk));
  request.on('end', () => {
    const url = new URL(request.url, 'http://127.0.0.1');
    const reply = (status, type, body) => {
      response.writeHead(status, type ? { 'Content-Type': type } : {});
      response.end(body);
    };
    if (!(url.pathname in ROUTES)) {
      const file = path.join(args['web-root'], 'index.html');
      if (url.pathname === '/' && existsSync(file)) reply(200, 'text/html; charset=utf-8', readFileSync(file));
      else reply(404, 'text/plain; charset=utf-8', '404 page not found\n');
      return;
    }
    try {
      const { method, headers } = request;
      const mine = touch(method, url.pathname, url.searchParams);
      const req = { method, origin: headers.origin, q: url.searchParams, body: Buffer.concat(chunks), mine, response };
      const out = answer(req, url.pathname);
      if (method === 'POST' && QUEUE_ROUTES.includes(url.pathname)) for (const check of [...bells]) check(false);
      const asJson = (body) => reply(200, 'application/json', `${JSON.stringify(body)}\n`);
      if (out?.held) out.held.then((body) => body && asJson(body));
      else if (out?.json !== undefined) asJson(out.json);
      else if (out?.text !== undefined) reply(200, 'text/plain; charset=utf-8', out.text);
      else reply(204);
    } catch (err) {
      if (!(err instanceof Refusal)) throw err;
      reply(err.status, 'text/plain; charset=utf-8', `${err.message}\n`);
    }
  });
});

server.on('upgrade', (request, socket) => {
  if (mode === 'silent') return;
  const url = new URL(request.url, 'http://127.0.0.1');
  const no = (status, text) => socket.end(`HTTP/1.1 ${status} ${text}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
  const key = url.searchParams.get('key');
  const room = url.pathname === '/ws';
  if (!room && url.pathname !== '/handoff') return no(404, 'Not Found');
  if (!fromPage(request.headers.origin)) return no(403, 'Forbidden');
  if (room && url.searchParams.get('token') !== args.token) return no(403, 'Forbidden');
  if (room && !key) return no(400, 'Bad Request');

  const accept = createHash('sha1')
    .update(`${request.headers['sec-websocket-key']}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`)
    .digest('base64');
  socket.write(
    `HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${accept}\r\n\r\n`,
  );
  if (!room) return waitForHello(socket);
  if (!rooms.has(key)) rooms.set(key, new Map());
  seq += 1;
  rooms.get(key).set(socket, seq);
  const leave = () => rooms.get(key).delete(socket);
  // A tab only receives: whatever it sends is a close (or nothing the relay reads).
  socket.on('data', (chunk) => {
    if ((chunk[0] & 0x0f) === 0x8) socket.end();
  });
  socket.on('error', leave);
  socket.on('close', leave);
  // The order of JoinAndSeed.
  [last.get(key), docs.get(key), spans.get(key), spotlight].forEach((seed) => {
    if (seed) send([[socket]], seed);
  });
  return undefined;
});

// The discovery file, and the end once no instance is left (writeDiscovery, lifetime.step; a sleep of the machine is
// not told apart from silence here).
function startShared() {
  // The instance that started this relay may be gone: then nobody reads its output.
  process.stdout.on('error', () => {});
  const file = args['discovery-file'];
  if (file) {
    mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
    const entry = { protocol: 1, port, token: args.token, pid: process.pid };
    writeFileSync(`${file}.tmp`, JSON.stringify(entry), { mode: 0o600 });
    renameSync(`${file}.tmp`, file);
  }
  const timeout = (Number(args['idle-timeout']) > 0 ? Number(args['idle-timeout']) : 30) * 1000;
  const started = Date.now();
  let emptySince = null;
  setInterval(() => {
    const now = Date.now();
    [...seen].forEach(([client, at]) => now - at > timeout && drop(client));
    if (seen.size > 0) emptySince = null;
    else if (ever) emptySince ??= now;
    if (ever ? emptySince === null || now - emptySince < 2000 : now - started <= timeout) return;
    console.log('[shared] no Neovim instance attached any more, exiting');
    send(everyone(), Buffer.from([2]));
    if (file && existsSync(file) && JSON.parse(readFileSync(file, 'utf8')).token === args.token) rmSync(file);
    setTimeout(() => process.exit(0), 50);
  }, 1000);
}

// FindFreePort: the preferred port, else one of the 199 after it.
const preferred = Number(args.port);
let port = preferred;
server.on('error', (err) => {
  if (err.code !== 'EADDRINUSE') fail(`server error: ${err.message}`);
  port += 1;
  if (port >= preferred + 200) fail(`failed to find free port: none in [${preferred}, ${preferred + 200})`);
  server.listen(port, '127.0.0.1');
});
server.on('listening', () => {
  console.log(`Running on http://localhost:${port}\nws endpoint: ws://localhost:${port}/ws`);
  // Not a certificate: only the line Neovim reads the hash from (the page then falls back to the WebSocket).
  if (shared) startShared();
  if (webtransport) console.log(`wt cert-hash: ${createHash('sha256').update('mdview stand-in').digest('hex')}`);
});
server.listen(port, '127.0.0.1');
