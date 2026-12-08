// TESTS/browser/mermaid.e2e.mjs -- tier 3: ```mermaid blocks in a REAL browser with the real mermaid.
//
// Starts the built relay, feeds it a document with a diagram, a broken block, a private diagram and a block that
// tries to loosen the security settings, and checks what the page shows. jsdom cannot lay out SVG.
//
//   node TESTS/browser/mermaid.e2e.mjs        (needs `npm run build:go`, `npm run build`, chromium)
//
// Exit 0 = passed, 1 = failed, 77 = a prerequisite is missing (a reported skip, never a green run).
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const exe = resolve(
  root,
  'native/server',
  process.platform === 'win32' ? 'mdview-server.exe' : 'mdview-server',
);
const webRoot = resolve(root, 'dist/client');
const outDir = resolve(process.env.MDVIEW_E2E_OUT ?? resolve(root, 'TESTS/browser/out'));
const SKIP = 77;

let relay;
function skip(why) {
  console.log(`SKIP: ${why}`);
  relay?.kill();
  process.exit(SKIP);
}
if (!existsSync(exe)) skip(`relay binary missing: ${exe} (npm run build:go)`);
if (!existsSync(resolve(webRoot, 'index.html')))
  skip(`client bundle missing: ${webRoot} (npm run build)`);
let chromium;
try {
  ({ chromium } = await import('playwright-core'));
} catch {
  skip('playwright-core is not installed (npm install)');
}

const token = 'e2e-token';
const port = 43500 + Math.floor(Math.random() * 400);
const key = 'e2e/mermaid.md';
const base = `http://127.0.0.1:${port}`;
const fence = (info, body) => ['```' + info, body, '```', ''].join('\n');
const doc = [
  '# Diagrams',
  '',
  fence(
    'mermaid',
    'flowchart TD\n  A[Start] --> B[End]\n  click A "https://example.invalid/" "go"',
  ),
  fence('mermaid', 'flowchart TD\n  A[ --> '),
  fence(
    'mermaid',
    '%%{init: {"securityLevel": "loose", "htmlLabels": true, "themeCSS": "* { filter: none !important }"}}%%\n' +
      'flowchart TD\n  C["<img src=x onerror=window.__pwned=1>"] --> D',
  ),
  '````private',
  fence('mermaid', 'flowchart TD\n  S[Secret] --> T').trimEnd(),
  '````',
  '',
  'tail text',
].join('\n');

relay = spawn(
  exe,
  ['--port', String(port), '--token', token, '--web-root', webRoot, '--open=false'],
  {
    stdio: 'ignore',
  },
);
const failures = [];
const check = (cond, msg) => {
  console.log(`${cond ? '  ok   ' : '  FAIL '}${msg}`);
  if (!cond) failures.push(msg);
};
const post = (path, body) =>
  fetch(`${base}/${path}?key=${encodeURIComponent(key)}&token=${token}`, { method: 'POST', body });

let browser;
try {
  for (let i = 0; i < 50; i++) {
    try {
      if ((await fetch(`${base}/health`)).ok) break;
    } catch {
      /* not up yet */
    }
    await new Promise(r => setTimeout(r, 100));
  }
  try {
    browser = await chromium.launch();
  } catch (e) {
    skip(`no chromium for playwright-core: ${String(e).split('\n')[0]}`);
  }
  const page = await browser.newPage({
    viewport: { width: 900, height: 900 },
    colorScheme: 'light',
  });
  await page.goto(`${base}/?key=${encodeURIComponent(key)}&token=${token}`);
  await page.waitForSelector('body');
  await post('update', doc);
  await page.waitForFunction(
    () => document.querySelectorAll('#mdview-root pre.mdview-mermaid').length === 4,
    null,
    {
      timeout: 20000,
    },
  );
  await page.waitForFunction(
    () =>
      [...document.querySelectorAll('pre.mdview-mermaid')].every(p =>
        p.querySelector('svg, .mdview-mermaid-error'),
      ),
    null,
    { timeout: 30000 },
  );

  const state = () =>
    page.evaluate(() => {
      const hosts = [...document.querySelectorAll('pre.mdview-mermaid')];
      const priv = document.querySelector('[data-private]');
      return {
        drawn: hosts.map(h => !!h.querySelector('svg')),
        error: hosts[1].querySelector('.mdview-mermaid-error')?.textContent ?? '',
        source: hosts[1].querySelector('.mdview-mermaid-source')?.textContent ?? '',
        label: hosts[0].querySelector('svg')?.textContent ?? '',
        links: document.querySelectorAll('pre.mdview-mermaid a[href], pre.mdview-mermaid a[*|href]')
          .length,
        html: document.querySelectorAll('pre.mdview-mermaid foreignObject, pre.mdview-mermaid img')
          .length,
        pwned: window.__pwned === 1,
        blur: priv ? getComputedStyle(priv).filter : '',
        stray: [...document.querySelectorAll('svg')].filter(
          s => !s.closest('pre.mdview-mermaid, button'),
        ).length,
        fill: getComputedStyle(hosts[0].querySelector('svg .node rect')).fill,
        tail: document.body.innerText.includes('tail text'),
      };
    });
  const s = await state();
  check(
    s.drawn[0] && s.drawn[2] && s.drawn[3] && !s.drawn[1],
    `good blocks are diagrams (${s.drawn})`,
  );
  check(s.label.includes('Start') && s.label.includes('End'), 'the labels are drawn');
  check(
    s.error.length > 10 && s.source.includes('A[ -->'),
    'a broken block shows the error and its code',
  );
  check(s.tail, 'the rest of the page is there');
  check(s.links === 0, 'no link or click target in a diagram');
  check(s.html === 0 && !s.pwned, 'no HTML in labels, whatever the init directive says');
  check(s.blur.includes('blur'), `the private diagram stays blurred (${s.blur})`);
  check(s.stray === 0, 'nothing of a render is left outside its block');
  mkdirSync(outDir, { recursive: true });
  await page.screenshot({ path: resolve(outDir, 'mermaid.png'), fullPage: true });

  await page.emulateMedia({ colorScheme: 'dark' });
  await page.waitForTimeout(1500);
  const dark = await state();
  check(dark.fill !== s.fill, `dark mode draws again (${s.fill} -> ${dark.fill})`);

  // A live update keeps the scroll position and the unchanged diagram.
  await post('update', `${doc}\n\n${'more\n\n'.repeat(60)}`);
  await page.waitForFunction(() => document.body.innerText.includes('more'));
  await page.evaluate(() => (document.getElementById('mdview-root').scrollTop = 300));
  await post('update', `${doc}\n\n${'more\n\n'.repeat(61)}`);
  await page.waitForTimeout(800);
  const top = await page.evaluate(() => document.getElementById('mdview-root').scrollTop);
  check(Math.abs(top - 300) < 5, `the scroll position stays (${top})`);
  await page.screenshot({ path: resolve(outDir, 'mermaid-dark.png') });

  // A Neovim palette in ?theme= wins over the base theme, and the diagrams follow its dark background.
  const palette = ['nvim', 'c0caf5', '1a1b26', ...Array(8).fill('565f89'), 'ff9e64'].join('_');
  const themed = await browser.newPage({
    viewport: { width: 900, height: 900 },
    colorScheme: 'light',
  });
  await themed.goto(`${base}/?key=${encodeURIComponent(key)}&token=${token}&theme=${palette}`);
  await themed.waitForSelector('pre.mdview-mermaid svg', { timeout: 30000 });
  await themed.waitForTimeout(1500);
  const look = await themed.evaluate(() => ({
    bg: getComputedStyle(document.body).backgroundColor,
    heading: getComputedStyle(document.querySelector('#mdview-root h1')).color,
    fill: getComputedStyle(document.querySelector('pre.mdview-mermaid svg .node rect')).fill,
  }));
  check(look.bg === 'rgb(26, 27, 38)', `the background is the palette's (${look.bg})`);
  check(look.heading === 'rgb(255, 158, 100)', `headings take the Title color (${look.heading})`);
  check(look.fill === dark.fill, `the diagram is dark on it (${look.fill})`);
  await themed.screenshot({ path: resolve(outDir, 'nvim-theme.png') });

  // Images off or collapsed: a diagram fetches nothing from outside.
  const external = [
    fence('mermaid', 'flowchart TD\n  A@{ img: "http://probe.invalid/node.png", label: "x" }'),
    fence(
      'mermaid',
      'gantt\n  dateFormat YYYY-MM-DD\n  todayMarker stroke:url(//probe.invalid/css.png)\n  a : 2026-01-01, 3d',
    ),
    fence('mermaid', 'flowchart TD\n  P --> Q'),
  ].join('\n');
  for (const mode of ['off', 'collapsed']) {
    const quiet = await browser.newPage();
    const asked = [];
    await quiet.route('http://probe.invalid/**', route => {
      asked.push(route.request().url());
      return route.abort();
    });
    await quiet.goto(`${base}/?key=${mode}.md&token=${token}&images=${mode}`);
    await fetch(`${base}/update?key=${mode}.md&token=${token}`, { method: 'POST', body: external });
    await quiet.waitForSelector('pre.mdview-mermaid svg', { timeout: 30000 });
    await quiet.waitForTimeout(1500);
    check(asked.length === 0, `images ${mode}: a diagram asks for nothing outside (${asked})`);
    await quiet.close();
  }
  console.log(`screenshot: ${resolve(outDir, 'mermaid.png')}`);
} catch (e) {
  failures.push(String(e));
  console.log(`  FAIL ${e}`);
} finally {
  await browser?.close();
  relay.kill();
}
process.exit(failures.length ? 1 : 0);
