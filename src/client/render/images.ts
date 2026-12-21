// src/client/render/images.ts
//
// How images appear (browser.images, :MDView images): "inline" shows them with a
// small button that opens a lightbox, "collapsed" shows their alt text and loads
// a picture only when it is opened, "off" shows the alt text only. An image that
// cannot be loaded says so in its place instead of showing a broken icon.
//
// The <img> stays in the document in every mode (its address parked in
// data-mdview-src while it must not load), so copying keeps working; everything
// added here carries a class copyDoc.ts leaves out. Every node is built with DOM
// APIs: alt texts and paths are untrusted.

import { PATH_ATTR, REASON_ATTR } from './localImages';
import type { EditStateStorage } from './editState';

export type ImageMode = 'inline' | 'collapsed' | 'off';

export const PARKED_ATTR = 'data-mdview-src';
const MODES: ImageMode[] = ['inline', 'collapsed', 'off'];
const STORAGE_PREFIX = 'mdview-images:';

export function parseImageMode(value: unknown): ImageMode {
  return MODES.includes(value as ImageMode) ? (value as ImageMode) : 'inline';
}

function defaultStorage(): EditStateStorage | null {
  try {
    return window.sessionStorage;
  } catch {
    return null;
  }
}

/** The mode chosen for this tab and session, or null. */
export function readImageMode(
  token: string,
  key: string,
  storage: EditStateStorage | null = defaultStorage(),
): ImageMode | null {
  try {
    const raw = storage?.getItem(STORAGE_PREFIX + key) ?? '';
    const sep = raw.lastIndexOf(':');
    if (sep < 0 || raw.slice(0, sep) !== token) return null;
    return parseImageMode(raw.slice(sep + 1));
  } catch {
    return null;
  }
}

export function writeImageMode(
  token: string,
  key: string,
  mode: ImageMode,
  storage: EditStateStorage | null = defaultStorage(),
): void {
  try {
    storage?.setItem(STORAGE_PREFIX + key, `${token}:${mode}`);
  } catch {
    /* a reload then falls back to the URL */
  }
}

/** Whether `el` is, or sits in, private content that is still blurred. */
function isBlurred(el: Element, container: HTMLElement): boolean {
  if (container.classList.contains('mdview-reveal-all')) return false;
  for (let at: Element | null = el; at && at !== container; at = at.parentElement) {
    if (at.hasAttribute('data-private') && !at.hasAttribute('data-revealed')) return true;
  }
  return false;
}

export interface Lightbox {
  open(src: string, alt: string): void;
  close(): void;
  /** Close unless `container` still shows the open picture, unblurred. */
  sync(container: HTMLElement): void;
}

/** The one dialog the images of the page open in. */
export function createLightbox(doc: Document = document): Lightbox {
  const dialog = doc.createElement('dialog');
  dialog.className = 'mdview-lightbox';
  dialog.setAttribute('aria-label', 'Image');
  // Light dismiss where the browser has it; the click handler covers the rest.
  dialog.setAttribute('closedby', 'any');
  const bar = doc.createElement('div');
  bar.className = 'mdview-lightbox-bar';
  const button = (label: string, name: string): HTMLButtonElement => {
    const el = doc.createElement('button');
    el.type = 'button';
    el.textContent = label;
    el.title = name;
    el.setAttribute('aria-label', name);
    bar.append(el);
    return el;
  };
  const zoom = button('1:1', 'Original size');
  const shut = button('✕', 'Close');
  const stage = doc.createElement('div');
  stage.className = 'mdview-lightbox-stage';
  const picture = doc.createElement('img');
  stage.append(picture);
  dialog.append(bar, stage);

  const setZoom = (full: boolean): void => {
    dialog.classList.toggle('mdview-lightbox-full', full);
    zoom.setAttribute('aria-pressed', String(full));
  };
  const close = (): void => {
    if (dialog.open) dialog.close();
  };
  zoom.addEventListener('click', () => setZoom(zoom.getAttribute('aria-pressed') !== 'true'));
  shut.addEventListener('click', close);
  dialog.addEventListener('click', ev => {
    if (ev.target === dialog || ev.target === stage) close();
  });
  // The browser delivers `close` later (with the next frame): by then the
  // lightbox may show the next picture, which must keep its address.
  dialog.addEventListener('close', () => {
    if (!dialog.open) picture.removeAttribute('src');
  });
  doc.body.append(dialog);

  return {
    open(src, alt) {
      setZoom(false);
      picture.alt = alt;
      picture.src = src;
      if (!dialog.open) dialog.showModal();
    },
    close,
    sync(container) {
      if (!dialog.open) return;
      const src = picture.getAttribute('src');
      const shown = Array.from(container.querySelectorAll('img')).some(
        img =>
          (img.getAttribute('src') === src || img.getAttribute(PARKED_ATTR) === src) &&
          !isBlurred(img, container),
      );
      if (!shown) close();
    },
  };
}

const GENERATED = '.mdview-img-button, .mdview-img-label, .mdview-img-error';

/** Undo an earlier pass, so a mode can change without a re-render. */
function reset(container: HTMLElement): void {
  container.querySelectorAll(GENERATED).forEach(el => el.remove());
  container.querySelectorAll('.mdview-img').forEach(box => {
    box.replaceWith(...Array.from(box.childNodes));
  });
  container.querySelectorAll<HTMLImageElement>('img').forEach(img => {
    img.hidden = false;
    const parked = img.getAttribute(PARKED_ATTR);
    if (parked !== null) {
      img.setAttribute('src', parked);
      img.removeAttribute(PARKED_ATTR);
    }
  });
}

/** Whether `link` holds nothing but `img`, so a button belongs outside it. */
function onlyImage(link: Element, img: Element): boolean {
  return link.children.length === 1 && link.firstElementChild === img && !link.textContent?.trim();
}

/** Show the images of `container` as `mode` says. Safe to call again. */
export function applyImages(container: HTMLElement, mode: ImageMode, lightbox: Lightbox): void {
  reset(container);
  const doc = container.ownerDocument;

  const span = (className: string, text: string): HTMLSpanElement => {
    const el = doc.createElement('span');
    el.className = className;
    el.textContent = text;
    return el;
  };

  container.querySelectorAll<HTMLImageElement>('img').forEach(img => {
    const alt = img.getAttribute('alt') || 'image';
    const link = img.closest('a');
    // The element the button goes next to: the whole link when the image is it.
    const host: Element = link && onlyImage(link, img) ? link : img;
    const box = doc.createElement('span');
    box.className = 'mdview-img';
    host.before(box);
    box.append(host);

    // `data-private` may sit on the picture or its link instead of around it:
    // whatever is added here (label, message, button) must be blurred too.
    const secret = img.closest('[data-private]') !== null;
    const shield = (el: HTMLElement): void => {
      if (secret && !el.parentElement?.closest('[data-private]')) el.dataset.private = '';
    };
    shield(box);

    const fail = (reason: string): void => {
      box.querySelectorAll(GENERATED).forEach(el => el.remove());
      img.hidden = true;
      const path = img.getAttribute(PATH_ATTR) ?? img.getAttribute('src') ?? alt;
      box.append(span('mdview-img-error', `Image ${reason}: ${path}`));
    };

    const src = img.getAttribute('src');
    const reason = img.getAttribute(REASON_ATTR);
    if (reason !== null) {
      fail(`not shown (${reason})`);
      return;
    }
    if (src === null) return;

    // A tooltip is not blurred: a private picture is not named in one.
    const named = secret ? 'image' : alt;

    const opener = (label: string, name: string): HTMLButtonElement => {
      const el = doc.createElement('button');
      el.type = 'button';
      el.className = 'mdview-img-button';
      el.textContent = label;
      el.title = name;
      el.setAttribute('aria-label', name);
      el.addEventListener('click', ev => {
        // Blurred: let the click reach the private block, which reveals it.
        if (isBlurred(el, container) || isBlurred(img, container)) return;
        ev.preventDefault();
        ev.stopPropagation(); // neither the link nor the block editor
        lightbox.open(src, alt);
      });
      return el;
    };
    // A button inside a link would be a control within a control.
    const addButton = (el: HTMLButtonElement): void => {
      const outer = box.closest('a');
      if (outer) outer.after(el);
      else box.append(el);
      shield(el);
    };

    if (mode === 'inline') {
      img.addEventListener('error', () => fail('could not be loaded'), { once: true });
      addButton(opener('⤢', `Enlarge ${named}`));
      return;
    }

    img.setAttribute(PARKED_ATTR, src);
    img.removeAttribute('src');
    img.hidden = true;
    if (mode === 'off') {
      box.append(span('mdview-img-label', alt));
      return;
    }
    if (link) {
      // The label stays the link; the symbol next to it opens the picture.
      box.append(span('mdview-img-label', alt));
      addButton(opener('🖼', `Show ${named}`));
    } else {
      addButton(opener(`🖼 ${alt}`, `Show ${named}`));
    }
  });
}
