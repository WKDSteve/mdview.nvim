// @vitest-environment jsdom
import { beforeEach, describe, expect, it } from 'vitest';
import { isImagePath, needsRerenderAfterDocChange } from '../../src/client/render/fileKind';
import { imageVersion, renderImageView } from '../../src/client/render/imageView';

let container: HTMLElement;

beforeEach(() => {
  document.body.innerHTML = '';
  container = document.createElement('div');
  document.body.append(container);
});

const img = () => container.querySelector('img');
const query = () => new URL(img()?.getAttribute('src') ?? '', 'http://x').searchParams;

describe('picture documents', () => {
  it('are told by their extension, in any case', () => {
    expect(['a.png', 'b.SVG', 'c.Jpeg', 'd.gif', 'e.webp', 'f.bmp'].every(isImagePath)).toBe(true);
    expect(isImagePath('a.md')).toBe(false);
    expect(isImagePath('.png')).toBe(false);
  });

  it('show the file as an <img> from the asset route, by its name only', () => {
    renderImageView(container, 'mdview-image:5-0-12', 'C:/case/a b#1.svg', 'k', 'tok');
    expect(container.children).toHaveLength(1);
    expect(img()?.getAttribute('src')).toMatch(/^\/asset\?/);
    expect(query().get('path')).toBe('a b#1.svg');
    expect(query().get('v')).toBe('5-0-12');
    expect(img()?.alt).toBe('a b#1.svg');
    // Never markup of the file itself.
    expect(container.querySelector('svg')).toBeNull();
  });

  it('load again only when the file changed', () => {
    renderImageView(container, 'mdview-image:1-0-1', 'C:/a.png', 'k', 't');
    const first = img();
    expect(renderImageView(container, 'mdview-image:1-0-1', 'C:/a.png', 'k', 't')).toBe(false);
    // The text of the next document arrives before the ping that names it.
    expect(renderImageView(container, '# Next', 'C:/a.png', 'k', 't')).toBe(false);
    expect(img()).toBe(first);
    expect(renderImageView(container, 'mdview-image:2-0-1', 'C:/a.png', 'k', 't')).toBe(true);
    expect(query().get('v')).toBe('2-0-1');
  });

  it('replace the document that was on screen', () => {
    container.innerHTML = '<h1>old text</h1>';
    renderImageView(container, 'mdview-image:1-0-1', 'C:/a.png', 'k', 't');
    expect(container.textContent).toBe('');
  });

  it('say so when there is no session to load them with', () => {
    renderImageView(container, 'mdview-image:1-0-1', 'C:/a.png', 'k', null);
    expect(img()?.hasAttribute('src')).toBe(false);
  });

  it('is a marker only as a whole', () => {
    expect(imageVersion('mdview-image:1-2-3\n')).toBe('1-2-3');
    expect(imageVersion('mdview-image:1-2-3 and text')).toBeNull();
    expect(imageVersion('mdview-image:1&token=x')).toBeNull();
  });

  it('are rendered again when the ping names another picture or document', () => {
    expect(needsRerenderAfterDocChange(true, 'C:/a.md', 'C:/a.png')).toBe(true);
    // A reloaded tab: the marker was held back, nothing is rendered yet.
    expect(needsRerenderAfterDocChange(null, null, 'C:/a.png')).toBe(true);
    expect(needsRerenderAfterDocChange(null, null, 'C:/a.md')).toBe(false);
    expect(needsRerenderAfterDocChange(false, 'C:/a.png', 'C:/b.png')).toBe(true);
    expect(needsRerenderAfterDocChange(false, 'C:/a.png', 'C:/a.md')).toBe(true);
    expect(needsRerenderAfterDocChange(false, 'C:/a.png', 'C:/a.png')).toBe(false);
  });
});
