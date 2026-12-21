// @vitest-environment jsdom
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { buildCopyContent } from '../../src/client/render/copyDoc';
import { parseControl } from '../../src/client/render/controlMessage';
import {
  applyImages,
  createLightbox,
  parseImageMode,
  readImageMode,
  writeImageMode,
  type Lightbox,
} from '../../src/client/render/images';
import { localImagePath, resolveLocalImages } from '../../src/client/render/localImages';
import { headingAnchors } from '../../src/client/render/linkHover';

const DOC = 'C:/notes/sub/doc.md';

let container: HTMLElement;
let lightbox: Lightbox & { open: ReturnType<typeof vi.fn> };

beforeEach(() => {
  document.body.innerHTML = '';
  container = document.createElement('div');
  document.body.append(container);
  lightbox = { open: vi.fn(), close: vi.fn(), sync: vi.fn() };
});

function show(html: string, mode: 'inline' | 'collapsed' | 'off' = 'inline'): void {
  container.innerHTML = html;
  resolveLocalImages(container, 'k', 'tok', DOC);
  applyImages(container, mode, lightbox);
}

const pathOf = (img: Element): string | null =>
  new URL(img.getAttribute('src') ?? '', 'http://x').searchParams.get('path');
const button = () => container.querySelector<HTMLButtonElement>('.mdview-img-button');
const message = () => container.querySelector('.mdview-img-error')?.textContent;

describe('local image paths', () => {
  it('decodes what the renderer encoded, once', () => {
    show('<img src="my%20pic.png"><img src="%C3%BC/a%5Cb.png"><img src="a.png?raw=true#x">');
    expect(Array.from(container.querySelectorAll('img'), pathOf)).toEqual([
      'my pic.png',
      'ü/a/b.png',
      'a.png',
    ]);
  });

  it('makes an absolute path below the document folder relative', () => {
    show(
      '<img src="#mdview-local:c:%5CNotes%5Csub%5Cimg%5Cs.png"><img src="#mdview-local:file:///C:/notes/sub/t.png">',
    );
    expect(Array.from(container.querySelectorAll('img'), pathOf)).toEqual(['img/s.png', 't.png']);
  });

  it('says why a picture outside the folder or of another type is not shown', () => {
    show('<img src="#mdview-local:D:/x/shot.png" alt="a">');
    expect(message()).toBe('Image not shown (outside the document folder): D:/x/shot.png');
    expect(container.querySelector('img')?.hasAttribute('src')).toBe(false);
    show('<img src="../up.png">');
    expect(message()).toBe('Image not shown (outside the document folder): ../up.png');
    show('<img src="scan.tiff">');
    expect(message()).toBe('Image not shown (unsupported file type): scan.tiff');
  });

  it('does not claim a failed load is a missing file', () => {
    show('<p><img src="gone%20away.png" alt="a"></p>');
    expect(button()).not.toBeNull();
    container.querySelector('img')?.dispatchEvent(new Event('error'));
    expect(message()).toBe('Image could not be loaded: gone away.png');
    expect(button()).toBeNull();
  });

  it('knows which targets are files', () => {
    expect(localImagePath('/root/abs.png')).toBe('/root/abs.png');
    expect(localImagePath('//cdn/x.png')).toBeNull();
    expect(localImagePath('https://x/y.png')).toBeNull();
    expect(localImagePath('data:image/png;base64,AA')).toBeNull();
  });
});

describe('image modes', () => {
  const HTML = '<p><img src="a.png" alt="shot"></p>';

  it('inline: loads the picture and offers the lightbox', () => {
    show(HTML);
    expect(container.querySelector('img')?.getAttribute('src')).toContain('/asset?');
    button()?.click();
    expect(lightbox.open).toHaveBeenCalledWith(expect.stringContaining('path=a.png'), 'shot');
  });

  it('collapsed: loads nothing until the button opens it', () => {
    show(HTML, 'collapsed');
    expect(container.querySelector('img')?.hasAttribute('src')).toBe(false);
    expect(button()?.textContent).toBe('🖼 shot');
    button()?.click();
    expect(lightbox.open).toHaveBeenCalledWith(expect.stringContaining('path=a.png'), 'shot');
  });

  it('off: the alt text only', () => {
    show(HTML, 'off');
    expect(button()).toBeNull();
    expect(container.querySelector('img')?.hidden).toBe(true);
    expect(container.querySelector('.mdview-img-label')?.textContent).toBe('shot');
  });

  it('changes the mode without a re-render and leaves no trace', () => {
    show(HTML, 'collapsed');
    applyImages(container, 'off', lightbox);
    applyImages(container, 'inline', lightbox);
    expect(container.querySelectorAll('.mdview-img')).toHaveLength(1);
    expect(container.querySelectorAll('.mdview-img-button')).toHaveLength(1);
    expect(container.querySelector('img')?.getAttribute('src')).toContain('/asset?');
    expect(container.querySelector('img')?.hidden).toBe(false);
  });

  it.each(['inline', 'collapsed'] as const)('%s: a linked picture keeps its link', mode => {
    show('<p><a href="other.md"><img src="a.png" alt="shot"></a></p>', mode);
    expect(button()?.closest('a')).toBeNull();
    expect(container.querySelector('a img')).not.toBeNull();
    const linkClicks = vi.fn();
    container.querySelector('a')?.addEventListener('click', linkClicks);
    button()?.click();
    expect(linkClicks).not.toHaveBeenCalled();
    expect(lightbox.open).toHaveBeenCalled();
  });

  it('keeps a blurred picture out of the lightbox until it is revealed', () => {
    show('<div data-private=""><p><img src="a.png"></p></div>', 'collapsed');
    const reveal = vi.fn();
    container.addEventListener('click', reveal);
    button()?.click();
    expect(lightbox.open).not.toHaveBeenCalled();
    expect(reveal).toHaveBeenCalled();
    container.classList.add('mdview-reveal-all');
    button()?.click();
    expect(lightbox.open).toHaveBeenCalled();
  });

  it.each([
    '<p><img data-private="" src="s.png" alt="Secret"></p>',
    '<p><a data-private="" href="u.md"><img src="s.png" alt="Secret"></a></p>',
    '<p><a href="u.md"><span data-private=""><img src="s.png" alt="Secret"></span></a></p>',
    '<div data-private=""><p><img src="s.png" alt="Secret"></p></div>',
  ])('blurs whatever it adds to a private picture: %s', html => {
    for (const mode of ['inline', 'collapsed', 'off'] as const) {
      show(html, mode);
      container.querySelectorAll('.mdview-img-button, .mdview-img-label').forEach(el => {
        expect(el.closest('[data-private]'), mode).not.toBeNull();
        expect(`${el.getAttribute('title')} ${el.getAttribute('aria-label')}`).not.toContain(
          'Secret',
        );
      });
      button()?.click();
      expect(lightbox.open).not.toHaveBeenCalled();
      container.querySelector('img')?.dispatchEvent(new Event('error'));
      const failed = container.querySelector('.mdview-img-error');
      if (failed) expect(failed.closest('[data-private]'), mode).not.toBeNull();
    }
  });

  it('keeps a file name with # and drops a suffix after the extension', () => {
    expect(localImagePath('shot#1.png')).toBe('shot#1.png');
    expect(localImagePath('a.png#gh-dark-mode-only')).toBe('a.png');
  });

  it('leaves heading anchors as the Markdown has them', () => {
    for (const mode of ['collapsed', 'off'] as const) {
      show('<h2 data-sourcepos="1:1-1:9"><img src="l.png" alt="logo"> Title</h2>', mode);
      expect(headingAnchors(container)[0].slug).toBe('title');
    }
  });

  it('copies what the page shows as an image, not the controls', () => {
    for (const mode of ['inline', 'collapsed', 'off'] as const) {
      show('<p>x <img src="a.png" alt="shot"> <img src="https://x/y.png" alt="web"></p>', mode);
      const { html, text } = buildCopyContent(container, null);
      expect(html).toContain('shot');
      expect(html).toContain('src="https://x/y.png"');
      expect(html).not.toMatch(/button|token|🖼|⤢|hidden/);
      expect(text.trim()).toBe('x shot');
    }
  });

  it('is chosen by URL, Neovim and the tab', () => {
    expect(parseImageMode('off')).toBe('off');
    expect(parseImageMode('huge')).toBe('inline');
    expect(parseControl('{"images":"collapsed"}')?.images).toBe('collapsed');
    const map = new Map<string, string>();
    const storage = {
      getItem: (k: string) => map.get(k) ?? null,
      setItem: (k: string, v: string) => void map.set(k, v),
    };
    writeImageMode('t', 'k', 'off', storage);
    expect(readImageMode('t', 'k', storage)).toBe('off');
    expect(readImageMode('other', 'k', storage)).toBeNull();
  });
});

describe('lightbox', () => {
  beforeEach(() => {
    // jsdom has no modal dialogs.
    HTMLDialogElement.prototype.showModal = function () {
      this.open = true;
    };
    HTMLDialogElement.prototype.close = function () {
      this.open = false;
      this.dispatchEvent(new Event('close'));
    };
  });

  it('closes when the picture is gone or blurred after a render', () => {
    const box = createLightbox();
    const dialog = document.querySelector('dialog') as HTMLDialogElement;
    container.innerHTML = '<p><img src="a.png"></p>';
    box.open('a.png', 'a');
    box.sync(container);
    expect(dialog.open).toBe(true);
    container.innerHTML = '<div data-private=""><p><img src="a.png"></p></div>';
    box.sync(container);
    expect(dialog.open).toBe(false);
  });

  it('keeps the picture when the close event of the one before arrives late', () => {
    const box = createLightbox();
    const dialog = document.querySelector('dialog') as HTMLDialogElement;
    box.open('a.png', 'a');
    HTMLDialogElement.prototype.close = function () {
      this.open = false; // the event comes with the next frame
    };
    box.close();
    box.open('b.png', 'b');
    dialog.dispatchEvent(new Event('close'));
    expect(dialog.querySelector('img')?.getAttribute('src')).toBe('b.png');
  });

  it('opens, zooms to the original size and closes by button or click beside', () => {
    const box = createLightbox();
    const dialog = document.querySelector('dialog') as HTMLDialogElement;
    const [zoom, shut] = Array.from(dialog.querySelectorAll('button'));
    box.open('data:image/png;base64,AA', 'shot');
    expect(dialog.open).toBe(true);
    zoom.click();
    expect(dialog.classList.contains('mdview-lightbox-full')).toBe(true);
    expect(zoom.getAttribute('aria-pressed')).toBe('true');
    dialog.querySelector('img')?.click();
    expect(dialog.open).toBe(true);
    (dialog.querySelector('.mdview-lightbox-stage') as HTMLElement).click();
    expect(dialog.open).toBe(false);
    box.open('data:image/png;base64,AA', 'shot');
    expect(dialog.classList.contains('mdview-lightbox-full')).toBe(false);
    shut.click();
    expect(dialog.open).toBe(false);
    expect(dialog.querySelector('img')?.hasAttribute('src')).toBe(false);
  });
});
