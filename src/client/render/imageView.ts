// src/client/render/imageView.ts
//
// The preview of a picture file (a buffer on a .png, .svg, ...): the picture
// itself, loaded as an <img> from the relay's /asset route. An <img> only: an
// SVG shown that way runs no script and loads nothing.
//
// What Neovim pushes for such a buffer is a marker, not the file (see
// lua/mdview/helper/image_file.lua). It changes with the file, so a saved
// picture is loaded again instead of coming from the browser's cache.

import { PATH_ATTR, REASON_ATTR } from './localImages';

const MARKER = /^mdview-image:([0-9-]+)$/;

/** The version in a picture marker, or null when `text` is no marker. */
export function imageVersion(text: string): string | null {
  return MARKER.exec(text.trim())?.[1] ?? null;
}

function baseName(path: string): string {
  return path.split(/[/\\]/).pop() ?? path;
}

/**
 * Show the picture `path` in `container`. The same picture with the same version
 * stays as it is (a re-render must not make it flicker); `text` that is no
 * marker leaves an already shown picture alone, it belongs to the document that
 * comes next.
 */
export function renderImageView(
  container: HTMLElement,
  text: string,
  path: string,
  key: string | null,
  token: string | null,
): boolean {
  const version = imageVersion(text);
  const shown = container.querySelector<HTMLElement>(':scope > .mdview-image-view');
  if (
    shown?.dataset.path === path &&
    (version === null || shown.dataset.version === version) &&
    !shown.querySelector('.mdview-img-error')
  ) {
    return false;
  }

  const doc = container.ownerDocument;
  const view = doc.createElement('div');
  view.className = 'mdview-image-view';
  view.dataset.path = path;
  view.dataset.version = version ?? '';

  const name = baseName(path);
  const img = doc.createElement('img');
  img.alt = name;
  img.setAttribute(PATH_ATTR, name);
  if (key && token) {
    const query = new URLSearchParams({ key, path: name, token });
    if (version !== null) query.set('v', version);
    img.setAttribute('src', `/asset?${query.toString()}`);
  } else {
    img.setAttribute(REASON_ATTR, 'no session token');
  }
  view.append(img);
  container.replaceChildren(view);
  return true;
}
