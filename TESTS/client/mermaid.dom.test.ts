// @vitest-environment jsdom
//
// ```mermaid blocks become diagrams: loaded only when needed, drawn from the
// block's text with mermaid in strict mode, only changed blocks drawn again, a
// broken block keeps its code, and nothing private reaches the open page.

import { describe, it, expect, vi, beforeEach } from 'vitest';
import {
  canLoad,
  createMermaidView,
  mermaidConfig,
  type MermaidApi,
} from '../../src/client/render/mermaid';
import { buildCopyContent } from '../../src/client/render/copyDoc';
import { buildPosIndex } from '../../src/client/render/sourcePos';

function standIn() {
  const rendered: string[] = [];
  const stages: (Element | undefined)[] = [];
  const api: MermaidApi = {
    initialize: vi.fn(),
    render: vi.fn(async (id: string, source: string, stage?: Element) => {
      rendered.push(source);
      stages.push(stage);
      if (source.includes('broken')) throw new Error('Parse error on line 1');
      return { svg: `<svg id="${id}"><a href="https://x.test">${source}</a></svg>` };
    }),
  };
  const load = vi.fn(async () => api);
  return { api, load, rendered, stages };
}

const block = (source: string, pos = '1:1-3:3') =>
  `<pre data-sourcepos="${pos}"><code class="language-mermaid">${source}</code></pre>`;

let root: HTMLElement;
const render = (html: string) => {
  root.innerHTML = html;
};

beforeEach(() => {
  document.body.innerHTML = '';
  root = document.createElement('div');
  document.body.appendChild(root);
});

describe('mermaid blocks', () => {
  it('does not load mermaid for a document without such a block', async () => {
    const m = standIn();
    const view = createMermaidView({ load: m.load });
    render('<pre><code class="language-js">a</code></pre>');
    view.apply(root);
    await view.idle();
    expect(m.load).not.toHaveBeenCalled();
  });

  it('draws the block from its text, keeps its position and leaves no pre > code', async () => {
    const m = standIn();
    const onDrawn = vi.fn();
    const view = createMermaidView({ load: m.load, onDrawn });
    render(block('graph TD; A--&gt;B', '4:1-6:3'));
    view.apply(root);
    // Nothing for a highlighter to replace, even before the diagram is there.
    expect(root.querySelector('pre > code')).toBeNull();
    await view.idle();
    const pre = root.querySelector('pre')!;
    expect(pre.querySelector('svg')).not.toBeNull();
    expect(pre.getAttribute('data-sourcepos')).toBe('4:1-6:3');
    expect(m.rendered).toEqual(['graph TD; A-->B']);
    expect(pre.querySelector('a')!.hasAttribute('href')).toBe(false);
    expect(onDrawn).toHaveBeenCalledTimes(1);
    expect(document.querySelector('.mdview-mermaid-stage')).toBeNull();
    expect((m.stages[0] as HTMLElement).style.visibility).toBe('hidden');
  });

  it('runs strict, without HTML labels, and locks that against the document', () => {
    const config = mermaidConfig(false);
    expect(config.securityLevel).toBe('strict');
    expect(config.htmlLabels).toBe(false);
    for (const key of ['securityLevel', 'htmlLabels', 'themeCSS', 'themeVariables']) {
      expect(config.secure).toContain(key);
    }
    expect(mermaidConfig(true).theme).toBe('dark');
  });

  it('draws only a changed block again, the others come from the cache at once', async () => {
    const m = standIn();
    const view = createMermaidView({ load: m.load });
    render(block('one') + block('two'));
    view.apply(root);
    await view.idle();
    render(block('one') + block('three'));
    view.apply(root);
    const [first, second] = Array.from(root.querySelectorAll('pre'));
    expect(first.textContent).toBe('one');
    expect(first.querySelector('svg')).not.toBeNull();
    // The old picture stands in until the new one is drawn.
    expect(second.textContent).toBe('two');
    expect(second.classList.contains('mdview-mermaid-stale')).toBe(true);
    await view.idle();
    expect(second.textContent).toBe('three');
    expect(m.rendered).toEqual(['one', 'two', 'three']);
  });

  it('gives two equal blocks their own ids', async () => {
    const view = createMermaidView({ load: standIn().load });
    render(block('same') + block('same'));
    view.apply(root);
    await view.idle();
    const ids = Array.from(root.querySelectorAll('svg')).map(svg => svg.id);
    expect(new Set(ids).size).toBe(2);
  });

  it('shows the error and the code of a broken block, the rest stays', async () => {
    const view = createMermaidView({ load: standIn().load });
    render('<p>text</p>' + block('broken graph') + block('fine'));
    view.apply(root);
    await view.idle();
    const [bad, good] = Array.from(root.querySelectorAll('pre'));
    expect(bad.querySelector('.mdview-mermaid-error')!.textContent).toContain('Parse error');
    expect(bad.querySelector('.mdview-mermaid-source')!.textContent).toBe('broken graph');
    expect(good.querySelector('svg')).not.toBeNull();
    expect(root.querySelector('p')!.textContent).toBe('text');
  });

  it('draws a private diagram inside the private block', async () => {
    const view = createMermaidView({ load: standIn().load });
    render(`<div data-private>${block('secret')}</div>`);
    view.apply(root);
    await view.idle();
    expect(root.querySelector('[data-private] svg')!.textContent).toBe('secret');
    expect(document.body.querySelectorAll('svg')).toHaveLength(1);
  });

  it('never shows a private diagram as the stand-in of another block', async () => {
    const view = createMermaidView({ load: standIn().load });
    render(`<div data-private>${block('secret')}</div>`);
    view.apply(root);
    await view.idle();
    render(block('public'));
    view.apply(root);
    expect(root.textContent).toBe('public');
    expect(root.querySelector('svg')).toBeNull();
  });

  it('copies the block, not the picture, and not while private', async () => {
    const view = createMermaidView({ load: standIn().load });
    render(block('graph A') + `<div data-private>${block('secret')}</div>`);
    view.apply(root);
    await view.idle();
    const copy = buildCopyContent(root, null);
    expect(copy.html).toContain('graph A');
    expect(copy.html).not.toContain('<svg');
    expect(copy.text).not.toContain('secret');
    expect(copy.html).not.toContain('secret');
  });

  it('is no code block for cursor, selection and highlighter', async () => {
    const view = createMermaidView({ load: standIn().load });
    render(block('graph A') + `<pre data-sourcepos="5:1-7:3"><code>x</code></pre>`);
    view.apply(root);
    expect(buildPosIndex(root).blocks.map(b => b.firstLine)).toEqual([6]);
    await view.idle();
    expect(buildPosIndex(root).blocks.map(b => b.firstLine)).toEqual([6]);
  });
});

describe('a diagram that can load something', () => {
  it.each([
    'flowchart TD\n  A@{ img: "x.png", label: "x" }',
    'flowchart TD\n  A@{\n    "img": "x.png"\n  }',
    'gantt\n  todayMarker stroke:url(//h.test/a.png)',
    'gantt\n  todayMarker stroke:url(/\t/h.test/a.png)',
    'gantt\n  todayMarker stroke:url(https:h.test)',
    'gantt\n  todayMarker stroke:\\75rl(a)',
    'gantt\n  todayMarker stroke:url(#47;#47;h.test)',
  ])('is recognized: %j', source => {
    expect(canLoad(source)).toBe(true);
  });

  it('leaves an ordinary diagram alone', () => {
    expect(canLoad('flowchart TD\n  A[img of #35; one] --> B@{ shape: rect }')).toBe(false);
  });

  const picture = 'flowchart TD\n A@{ img: "x.png" }';

  it('is not drawn without permission, and its code stays', async () => {
    const m = standIn();
    const view = createMermaidView({ load: m.load });
    view.allowLoading(false);
    render(block(picture) + block('graph TD; A--&gt;B'));
    view.apply(root);
    await view.idle();
    expect(m.rendered).toEqual(['graph TD; A-->B']);
    expect(root.querySelector('pre')?.textContent).toContain('not drawn');
    expect(root.querySelector('pre')?.textContent).toContain('x.png');
  });

  it('follows a change of the mode in both directions', async () => {
    const m = standIn();
    const view = createMermaidView({ load: m.load });
    render(block(picture));
    view.apply(root);
    await view.idle();
    expect(root.querySelector('svg')).not.toBeNull();
    view.allowLoading(false);
    expect(root.querySelector('svg')).toBeNull();
    view.allowLoading(true);
    await view.idle();
    expect(root.querySelector('svg')).not.toBeNull();
  });

  it('is not drawn when the mode changes while it waits', async () => {
    const m = standIn();
    const view = createMermaidView({ load: m.load });
    render(block(picture));
    view.apply(root);
    view.allowLoading(false);
    await view.idle();
    expect(m.rendered).toEqual([]);
  });
});
