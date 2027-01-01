// src/client/frame/dom.ts
//
// Small helpers the parts of the frame share: elements, icons, buttons. Text is
// always set as text: names of files and words from Neovim are no markup.

type Child = Node | string | null | undefined | false;

export function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  attrs: Record<string, string | boolean | undefined> = {},
  ...children: Child[]
): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  for (const [name, value] of Object.entries(attrs)) {
    if (value === undefined || value === false) continue;
    node.setAttribute(name, value === true ? '' : value);
  }
  node.append(...children.filter((c): c is Node | string => Boolean(c)));
  return node;
}

/** 24x24 line icons, drawn in the color of the text. */
const PATHS = {
  files:
    'M3 19V6a2 2 0 0 1 2-2h4l2 2h7a2 2 0 0 1 2 2v2M3 19l2.6-7.4A1 1 0 0 1 6.5 11H21a1 1 0 0 1 .95 1.3L19.6 18.6a2 2 0 0 1-1.9 1.4H4a1 1 0 0 1-1-1Z',
  view: 'M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12ZM12 9.2a2.8 2.8 0 1 0 0 5.6 2.8 2.8 0 0 0 0-5.6Z',
  write: 'M4 20l1-4.5L16.5 4a2 2 0 0 1 2.8 0l.7.7a2 2 0 0 1 0 2.8L8.5 19 4 20ZM14.5 6l3.5 3.5',
  present: 'M3 4h18M4.5 4v11h15V4M12 15v5M8.5 20h7',
  language: 'M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18ZM3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18',
  session: 'M3 12h4l2.5-7 5 14L17 12h4',
  options:
    'M4 7h9M17 7h3M15 4.8a2.2 2.2 0 1 0 0 4.4 2.2 2.2 0 0 0 0-4.4ZM4 17h3M11 17h9M9 14.8a2.2 2.2 0 1 0 0 4.4 2.2 2.2 0 0 0 0-4.4Z',
  find: 'M10.5 4a6.5 6.5 0 1 0 0 13 6.5 6.5 0 0 0 0-13ZM15.5 15.5 20 20',
  close: 'M6 6l12 12M18 6 6 18',
  pin: 'M9 4h6l-1 6 3 3H7l3-3ZM12 13v7',
  side: 'M4 5h16v14H4ZM10 5v14',
  frame: 'M4 5h16v14H4ZM4 10h16M9 10v9',
  plain: 'M4 5h16v14H4Z',
  outline: 'M4 6h16M8 12h12M8 18h12',
  document: 'M6 3h8l4 4v14H6ZM14 3v4h4',
} as const;
export type IconName = keyof typeof PATHS;

const SVG_NS = 'http://www.w3.org/2000/svg';

export function icon(name: IconName): SVGSVGElement {
  const svg = document.createElementNS(SVG_NS, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  svg.setAttribute('class', 'mdf-icon');
  const path = document.createElementNS(SVG_NS, 'path');
  path.setAttribute('d', PATHS[name]);
  svg.append(path);
  return svg;
}

export interface ButtonOptions {
  icon?: IconName;
  /** The text on the button; without it `name` is only its accessible name. */
  text?: string;
  name?: string;
  title?: string;
  class?: string;
  pressed?: boolean;
  onClick: () => void;
}

export function button(options: ButtonOptions): HTMLButtonElement {
  const node = el(
    'button',
    {
      type: 'button',
      class: options.class ?? 'mdf-button',
      title: options.title ?? (options.text ? undefined : options.name),
      'aria-label': options.name,
      'aria-pressed': options.pressed === undefined ? undefined : String(options.pressed),
    },
    options.icon && icon(options.icon),
    options.text && el('span', {}, options.text),
  );
  node.addEventListener('click', options.onClick);
  return node;
}

/** Empty and fill `parent`, keeping the keyboard on the button it was on (same place in the order). */
export function refill(parent: HTMLElement, children: Child[]): void {
  const focusable = (): HTMLElement[] =>
    Array.from(parent.querySelectorAll<HTMLElement>('button, input, select, summary'));
  const at = focusable().indexOf(document.activeElement as HTMLElement);
  parent.replaceChildren(...children.filter((c): c is Node | string => Boolean(c)));
  if (at >= 0) focusable()[at]?.focus({ preventScroll: true });
}
