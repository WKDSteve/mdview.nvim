// src/client/render/orphan.ts
//
// A tab whose session ended waits for the next one: it keeps asking its own
// origin for a relay (/handoff) and gets the URL of the new preview back.
// Neovim then opens no second tab (browser.reuse_orphan_tab).
//
// The old token is never sent: another program may hold the port by now. The
// tab names itself by a hash of it, and the answer is encrypted with a second
// hash that only the next Neovim session passes to its relay.

export interface OrphanOptions {
  /** `location.host` of the tab. */
  host: string;
  /** Token of the session that ended. */
  token: string;
  /** The new preview, as a query string ("?key=…&token=…"). */
  onUrl: (query: string) => void;
  /** Nobody came within `giveUpMs`. */
  onGiveUp: () => void;
  retryMs?: number;
  giveUpMs?: number;
  createSocket?: (url: string) => WebSocket;
}

const utf8 = new TextEncoder();

function sha256(text: string): Promise<ArrayBuffer> {
  return crypto.subtle.digest('SHA-256', utf8.encode(text));
}

function hex(buffer: ArrayBuffer): string {
  return Array.from(new Uint8Array(buffer), b => b.toString(16).padStart(2, '0')).join('');
}

/** The query in `sealed` (base64 of nonce and ciphertext), or null when it is not for this tab. */
async function open(sealed: string, token: string): Promise<string | null> {
  try {
    const raw = Uint8Array.from(atob(sealed), c => c.charCodeAt(0));
    const key = await crypto.subtle.importKey(
      'raw',
      await sha256(`key:${token}`),
      'AES-GCM',
      false,
      ['decrypt'],
    );
    const plain = await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv: raw.slice(0, 12) },
      key,
      raw.slice(12),
    );
    return new TextDecoder().decode(plain);
  } catch {
    return null;
  }
}

export function waitForSession(options: OrphanOptions): () => void {
  const retryMs = options.retryMs ?? 500;
  const create = options.createSocket ?? ((url: string) => new WebSocket(url));
  let done = false;
  let socket: WebSocket | null = null;
  // Scheduled from socket events, not from a timer, so a background tab keeps
  // retrying about once a second.
  let retry: ReturnType<typeof setTimeout> | undefined;

  const stop = (): void => {
    done = true;
    clearTimeout(retry);
    clearTimeout(deadline);
    socket?.close();
  };
  const deadline = setTimeout(
    () => {
      stop();
      options.onGiveUp();
    },
    options.giveUpMs ?? 30 * 60_000,
  );

  const attempt = (): void => {
    if (done) return;
    const ws = create(`ws://${options.host}/handoff`);
    socket = ws;
    ws.onopen = () => {
      void sha256(`id:${options.token}`).then(id => {
        if (!done) ws.send(hex(id));
      });
    };
    ws.onmessage = ev => {
      void open(String(ev.data), options.token).then(query => {
        // A query only: the tab never leaves its own origin and path.
        if (done || !query?.startsWith('?')) return;
        stop();
        options.onUrl(query);
      });
    };
    ws.onclose = () => {
      if (!done) retry = setTimeout(attempt, retryMs);
    };
    ws.onerror = () => {};
  };

  attempt();
  return stop;
}
