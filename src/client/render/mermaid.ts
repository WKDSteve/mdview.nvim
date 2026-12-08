// src/client/render/mermaid.ts
//
// ```mermaid blocks as diagrams. The SVG is drawn in the page, after the
// sanitizer, from the text of the block; mermaid itself is only loaded when a
// document has such a block.
//
// The block stays a <pre> with its `data-sourcepos`, so scroll sync, the cursor
// marker and block editing treat it as before, and the highlighters (which look
// for `pre > code`) leave it alone. A diagram inside a private block sits inside
// `[data-private]` and is blurred with it.

/** The part of mermaid used here. */
export interface MermaidApi {
  initialize(config: Record<string, unknown>): void;
  render(id: string, source: string, container?: Element): Promise<{ svg: string }>;
}

export interface MermaidOptions {
  /** Loads mermaid (a test passes a stand-in). */
  load?: () => Promise<MermaidApi>;
  /** A diagram appeared after the render: positions below it have moved. */
  onDrawn?: () => void;
  log?: (message: string) => void;
}

export interface MermaidView {
  /** Turn the mermaid blocks of a fresh render into diagrams. */
  apply(root: HTMLElement): void;
  /**
   * Whether a diagram may fetch something (the image mode "inline"). Without it
   * a diagram that can name a picture or an address stays text.
   */
  allowLoading(allow: boolean): void;
  /** Draw the blocks of the last render again if light/dark has changed. */
  refreshTheme(): void;
  /** Resolves when the queued diagrams are drawn. */
  idle(): Promise<void>;
}

export const HOST_CLASS = 'mdview-mermaid';
export const SOURCE_ATTR = 'data-mermaid-source';
const STALE_CLASS = 'mdview-mermaid-stale';

// A document must not undo these with an %%{init}%% directive or frontmatter:
// themeCSS and friends would let one diagram restyle the page around it.
const LOCKED_KEYS = [
  'secure',
  'securityLevel',
  'startOnLoad',
  'maxTextSize',
  'maxEdges',
  'suppressErrorRendering',
  'htmlLabels',
  'flowchart',
  'theme',
  'themeCSS',
  'themeVariables',
  'fontFamily',
  'altFontFamily',
  'dompurifyConfig',
];

export function mermaidConfig(dark: boolean): Record<string, unknown> {
  return {
    startOnLoad: false,
    securityLevel: 'strict',
    htmlLabels: false,
    flowchart: { htmlLabels: false },
    suppressErrorRendering: true,
    theme: dark ? 'dark' : 'default',
    secure: LOCKED_KEYS,
  };
}

/** Whether the page behind `el` is dark, from the color actually painted. */
export function isDarkBackground(el: Element): boolean {
  const view = el.ownerDocument.defaultView;
  for (let node: Element | null = el; node && view; node = node.parentElement) {
    const match = /rgba?\(([^)]+)\)/.exec(view.getComputedStyle(node).backgroundColor);
    if (!match) continue;
    const [r, g, b, a = 1] = match[1].split(/[\s,/]+/).map(Number);
    if (a === 0) continue;
    return 0.2126 * r + 0.7152 * g + 0.0722 * b < 128;
  }
  return view?.matchMedia?.('(prefers-color-scheme: dark)').matches === true;
}

// Mermaid fetches while it draws (an `img:` node is loaded to be measured, a
// gantt `todayMarker` takes CSS), so cleaning the finished SVG is too late: the
// source decides. Deliberately wide: an address needs `//`, a scheme, or an
// escape that spells one of these.
const ADDRESS = /\/\/|\\|https?:|[#&](?:x0*(?:2f|3a|5c)|0*(?:47|58|92)|sol|colon|bsol);/i;
const NOT_LOADED = 'not drawn, it can load a picture (images are not shown)';

export function canLoad(source: string): boolean {
  // A URL parser drops tabs and line breaks.
  if (ADDRESS.test(source.replace(/[\t\r\n]/g, ''))) return true;
  // `img` anywhere after the first `@{`: one pass, however many there are.
  const shape = source.indexOf('@{');
  return shape >= 0 && /\bimg\b/i.test(source.slice(shape));
}

type Drawing = { id: string; svg: string } | { error: string };

const CACHE_SIZE = 64;

async function loadMermaid(): Promise<MermaidApi> {
  return (await import('mermaid')).default as unknown as MermaidApi;
}

export function createMermaidView(opts: MermaidOptions = {}): MermaidView {
  const load = opts.load ?? loadMermaid;
  const cache = new Map<string, Drawing>();
  let hosts: HTMLElement[] = [];
  // The last drawing at each position, shown while a changed block is drawn.
  // Never one from a private block: after an edit it could land in the open.
  const previous: (Drawing | null)[] = [];
  let api: Promise<MermaidApi> | null = null;
  let queue: Promise<void> = Promise.resolve();
  let serial = 0;
  let shownDark: boolean | null = null;
  let loading = true;

  const nextId = (): string => `mdview-mmd-${++serial}-x`;

  const isPrivate = (host: Element): boolean => host.closest('[data-private]') !== null;

  const sourceNode = (host: HTMLElement): HTMLElement => {
    const span = host.ownerDocument.createElement('span');
    span.className = 'mdview-mermaid-source';
    span.textContent = host.getAttribute(SOURCE_ATTR);
    return span;
  };

  const show = (host: HTMLElement, drawing: Drawing): void => {
    if ('error' in drawing) {
      const note = host.ownerDocument.createElement('span');
      note.className = 'mdview-mermaid-error';
      note.textContent = `Mermaid: ${drawing.error}`;
      host.replaceChildren(note, sourceNode(host));
      return;
    }
    // Two blocks with the same text must not share ids.
    host.innerHTML = drawing.svg.split(drawing.id).join(nextId());
    // No navigation out of a diagram.
    host.querySelectorAll('a').forEach(a => {
      a.removeAttribute('href');
      a.removeAttribute('xlink:href');
    });
  };

  const remember = (key: string, drawing: Drawing): void => {
    cache.delete(key);
    cache.set(key, drawing);
    if (cache.size > CACHE_SIZE) cache.delete(cache.keys().next().value as string);
  };

  const draw = async (source: string, dark: boolean, doc: Document): Promise<Drawing> => {
    // Off screen and invisible: mermaid measures in the document, and a private
    // diagram must not flash up there.
    const stage = doc.createElement('div');
    stage.className = 'mdview-mermaid-stage';
    stage.setAttribute('aria-hidden', 'true');
    stage.style.cssText = 'position:absolute;left:-99999px;top:0;visibility:hidden';
    try {
      api ??= load();
      const mermaid = await api;
      mermaid.initialize(mermaidConfig(dark));
      doc.body.appendChild(stage);
      const id = nextId();
      const { svg } = await mermaid.render(id, source, stage);
      return { id, svg };
    } catch (err) {
      // A failed load is tried again with the next render.
      api?.catch(() => (api = null));
      return { error: err instanceof Error ? err.message : String(err) };
    } finally {
      stage.remove();
    }
  };

  const paint = (host: HTMLElement, index: number, dark: boolean): void => {
    const source = host.getAttribute(SOURCE_ATTR) ?? '';
    const key = `${dark ? 'd' : 'l'}\n${source}`;
    const hit = cache.get(key);
    host.classList.remove(STALE_CLASS);
    if (!loading && canLoad(source)) {
      show(host, { error: NOT_LOADED });
      previous[index] = null;
      return;
    }
    if (hit) {
      show(host, hit);
      previous[index] = isPrivate(host) ? null : hit;
      return;
    }
    const stale = previous[index];
    if (stale) {
      show(host, stale);
      host.classList.add(STALE_CLASS);
    }
    queue = queue.then(async () => {
      // A newer render has replaced this block already.
      if (!host.isConnected) return;
      // The mode may have changed while this waited.
      if (!loading && canLoad(source)) return;
      const drawing = cache.get(key) ?? (await draw(source, dark, host.ownerDocument));
      if ('error' in drawing) opts.log?.(`mermaid: ${drawing.error}`);
      else remember(key, drawing);
      if (!host.isConnected || host.getAttribute(SOURCE_ATTR) !== source) return;
      show(host, drawing);
      host.classList.remove(STALE_CLASS);
      previous[index] = isPrivate(host) ? null : drawing;
      opts.onDrawn?.();
    });
  };

  return {
    apply(root) {
      hosts = [];
      root.querySelectorAll<HTMLElement>('pre > code.language-mermaid').forEach(code => {
        const host = code.parentElement as HTMLElement;
        host.classList.add(HOST_CLASS);
        host.setAttribute(SOURCE_ATTR, code.textContent ?? '');
        host.replaceChildren(sourceNode(host));
        hosts.push(host);
      });
      previous.length = hosts.length;
      if (hosts.length === 0) return;
      shownDark = isDarkBackground(root);
      hosts.forEach((host, index) => paint(host, index, shownDark as boolean));
    },

    allowLoading(allow) {
      if (allow === loading) return;
      loading = allow;
      // A drawing of before must not come back as the stand-in of a block.
      previous.fill(null);
      hosts.forEach((host, index) => {
        if (host.isConnected) paint(host, index, shownDark as boolean);
      });
    },

    refreshTheme() {
      const first = hosts.find(host => host.isConnected);
      if (!first?.parentElement) return;
      const dark = isDarkBackground(first.parentElement);
      if (dark === shownDark) return;
      shownDark = dark;
      hosts.forEach((host, index) => {
        if (host.isConnected) paint(host, index, dark);
      });
    },

    idle: () => queue,
  };
}
