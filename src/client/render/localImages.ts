// src/client/render/localImages.ts
//
// Rewrite local <img src="..."> targets to the /asset route so they
// actually load. The WASM renderer already produces correct <img> markup
// for `![alt](path)` (see native/wasm-render's own tests) — the gap is
// resolution, not rendering: a bare relative src resolves against the
// PAGE's own URL in the browser, not the previewed document's directory on
// disk, and the relay's plain http.FileServer is rooted at the client
// bundle, not the document. See native/server/main.go's handleAsset for the
// server side (token-authed, clamped to the document's directory,
// image-extension allowlist).
//
// The renderer percent-encodes the target ("my pic.png" -> "my%20pic.png"), so
// it is decoded once before it goes into the query. A Windows or file: path
// arrives as "#mdview-local:…" (the sanitizer would drop it otherwise); an
// absolute path below the document's folder is made relative, one outside it
// cannot be served and is marked for the message render/images.ts shows.
//
// A src with another scheme (http:, data:) or protocol-relative is left alone.
// Runs after each render on the trusted, already-sanitized DOM.

import { isExternalHref } from './externalLinks';

const LOCAL_MARK = '#mdview-local:';
const EXTENSIONS = /\.(png|jpe?g|gif|webp|bmp|svg)$/i;

/** Attribute naming the path as written, for messages. */
export const PATH_ATTR = 'data-mdview-path';
/** Attribute naming why an image cannot be loaded at all. */
export const REASON_ATTR = 'data-mdview-reason';

/** `text` with its percent escapes decoded once; as it is when they are malformed ("100%"). */
export function decodeTarget(text: string): string {
  try {
    return decodeURIComponent(text);
  } catch {
    return text;
  }
}

function isAbsolute(path: string): boolean {
  return path.startsWith('/') || /^[a-z]:/i.test(path);
}

/** The local file path behind `src`, or null when it is none. */
export function localImagePath(src: string | null | undefined): string | null {
  const s = (src ?? '').trim();
  if (s === '') return null;
  if (s.startsWith(LOCAL_MARK)) {
    const path = decodeTarget(s.slice(LOCAL_MARK.length))
      .replace(/\\/g, '/')
      .replace(/^file:(\/\/)?/i, '');
    return path.replace(/^\/+(?=[a-z]:)/i, '');
  }
  if (s.startsWith('//') || (isExternalHref(s) && !s.startsWith('/'))) return null;
  // `?raw=true` or `#gh-dark-mode-only` belong to the URL, not to the file name.
  // Only after the extension: `shot#1.png` is a file name.
  return decodeTarget(s.replace(/(\.(png|jpe?g|gif|webp|bmp|svg))[?#].*$/i, '$1')).replace(
    /\\/g,
    '/',
  );
}

/** True for an <img> src that points at a local file. */
export function isLocalImageSrc(src: string | null | undefined): boolean {
  return localImagePath(src) !== null;
}

/** `path` relative to the folder of `documentPath`, or null when it is outside. */
export function relativeToDocument(path: string, documentPath: string | null): string | null {
  if (!isAbsolute(path)) return path;
  const doc = (documentPath ?? '').replace(/\\/g, '/');
  const folder = doc.slice(0, doc.lastIndexOf('/') + 1);
  if (folder === '') return null;
  // Drive paths compare without regard to case.
  const fold = (p: string): string => (/^[a-z]:/i.test(p) ? p.toLowerCase() : p);
  return fold(path).startsWith(fold(folder)) ? path.slice(folder.length) : null;
}

/**
 * Rewrite every local <img src> under `root` to `/asset?key=…&path=…&token=…`.
 * No-op without both key and token — matches clientLog's own "missing token ->
 * do nothing" tolerance elsewhere in this client.
 */
export function resolveLocalImages(
  root: HTMLElement,
  key: string | null,
  token: string | null,
  documentPath: string | null = key,
): void {
  if (!key || !token) return;
  root.querySelectorAll<HTMLImageElement>('img').forEach(img => {
    const src = img.getAttribute('src');
    if (src === null) return;
    const path = localImagePath(src);
    if (path === null) return;
    img.setAttribute(PATH_ATTR, path);
    const relative = relativeToDocument(path, documentPath);
    if (relative === null || relative.startsWith('../')) {
      img.removeAttribute('src');
      img.setAttribute(REASON_ATTR, 'outside the document folder');
      return;
    }
    if (!EXTENSIONS.test(relative)) img.setAttribute(REASON_ATTR, 'unsupported file type');
    img.setAttribute(
      'src',
      `/asset?key=${encodeURIComponent(key)}&path=${encodeURIComponent(relative)}&token=${encodeURIComponent(token)}`,
    );
  });
}
