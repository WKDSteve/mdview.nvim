// src/client/render/appState.ts
//
// What the local app (the relay's --app mode, no Neovim) tells the page beyond
// what Neovim would: the control fields `app` and `browse`, and the requests
// only it takes. native/server/app.go is the other side.

export interface RecentItem {
  path: string;
  folder: boolean;
}

export interface OpenFolder {
  path: string;
  /** Relative to `path`, with slashes. */
  files: string[];
  truncated: boolean;
}

export interface AppState {
  /** No document in this tab: the start page. */
  start: boolean;
  recent: RecentItem[];
  folders: OpenFolder[];
  /** The path of each open document, by its id in the bar. */
  docs: { id: number; path: string }[];
}

/** One folder in the dialog that chooses what to open. */
export interface Browse {
  dir: string;
  parent: string | null;
  dirs: string[];
  files: string[];
  truncated: boolean;
}

const PREFIX = 'mdview-app:';
export const browseHref = (dir = ''): string => `${PREFIX}browse:${encodeURIComponent(dir)}`;
export const openPathHref = (path: string): string => `${PREFIX}open:${encodeURIComponent(path)}`;
export const openFolderHref = (path: string): string =>
  `${PREFIX}folder:${encodeURIComponent(path)}`;
export const closeFolderHref = (path: string): string =>
  `${PREFIX}close-folder:${encodeURIComponent(path)}`;
/** A tab introduces itself; one opened for a link says which, and where the link was. */
export const helloHref = (from?: string | null, link?: string | null): string =>
  from && link
    ? `${PREFIX}hello:${encodeURIComponent(from)}:${encodeURIComponent(link)}`
    : `${PREFIX}hello`;

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}
const texts = (raw: unknown): string[] =>
  Array.isArray(raw) ? raw.filter((v): v is string => typeof v === 'string' && v !== '') : [];
const objects = (raw: unknown): Record<string, unknown>[] =>
  Array.isArray(raw) ? raw.filter(isObject) : [];

export function parseApp(raw: unknown): AppState | undefined {
  if (!isObject(raw) || typeof raw.start !== 'boolean') return undefined;
  const state: AppState = { start: raw.start, recent: [], folders: [], docs: [] };
  for (const { path, folder } of objects(raw.recent)) {
    if (typeof path === 'string') state.recent.push({ path, folder: folder === true });
  }
  for (const { path, files, truncated } of objects(raw.folders)) {
    if (typeof path !== 'string') continue;
    state.folders.push({ path, files: texts(files), truncated: truncated === true });
  }
  for (const { id, path } of objects(raw.docs)) {
    if (typeof id === 'number' && typeof path === 'string') state.docs.push({ id, path });
  }
  return state;
}

export function parseBrowse(raw: unknown): Browse | undefined {
  if (!isObject(raw) || typeof raw.dir !== 'string') return undefined;
  return {
    dir: raw.dir,
    parent: typeof raw.parent === 'string' && raw.parent !== '' ? raw.parent : null,
    dirs: texts(raw.dirs),
    files: texts(raw.files),
    truncated: raw.truncated === true,
  };
}

/** `name` in `dir`, in the spelling of `dir`. */
export function joinPath(dir: string, name: string): string {
  const sep = dir.includes('\\') ? '\\' : '/';
  const tail = sep === '\\' ? name.replaceAll('/', '\\') : name;
  return dir.endsWith(sep) ? dir + tail : dir + sep + tail;
}

/** The last part of a path, and what is before it. */
export function splitPath(path: string): { folder: string; name: string } {
  const at = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
  if (at < 0 || at === path.length - 1) return { folder: '', name: path };
  return { folder: path.slice(0, at) || path.slice(0, at + 1), name: path.slice(at + 1) };
}

/** What a "Copy …" entry of the bar's menu puts on the clipboard; null for another entry. */
export function copiedPath(href: string, state: AppState): string | null {
  const ask = /^mdview-tab:do:copy-(abs|rel|name):(\d+):/.exec(href);
  const path = state.docs.find(doc => doc.id === Number(ask?.[2]))?.path;
  if (!ask || path === undefined) return null;
  if (ask[1] === 'abs') return path;
  if (ask[1] === 'name') return splitPath(path).name;
  const root = state.folders
    .map(folder => joinPath(folder.path, ''))
    .filter(start => path.startsWith(start))
    .sort((a, b) => b.length - a.length)[0];
  return root === undefined ? path : path.slice(root.length);
}

/** The address of a new tab that follows `link` of the view this page shows. */
export function newTabQuery(params: URLSearchParams, link: string): string {
  const next = new URLSearchParams({ app: '1', key: `app:${crypto.randomUUID()}` });
  for (const name of ['token', 'theme', 'hl']) {
    const value = params.get(name);
    if (value !== null) next.set(name, value);
  }
  next.set('from', params.get('key') ?? '');
  next.set('link', link);
  return `?${next}`;
}
