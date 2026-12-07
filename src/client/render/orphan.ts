// src/client/render/orphan.ts
//
// A tab whose session ended waits for the next one: it keeps asking its own
// origin for a relay (/handoff), shows that relay the token of the ended
// session, and gets the URL of the new preview back. Neovim then opens no
// second tab (browser.reuse_orphan_tab).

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
    ws.onopen = () => ws.send(options.token);
    ws.onmessage = ev => {
      const query = String(ev.data);
      // A query only: the tab never leaves its own origin and path.
      if (done || !query.startsWith('?')) return;
      stop();
      options.onUrl(query);
    };
    ws.onclose = () => {
      if (!done) retry = setTimeout(attempt, retryMs);
    };
    ws.onerror = () => {};
  };

  attempt();
  return stop;
}
