// TESTS/browser/frame.e2e.mjs -- tier 3: the controls around the document (src/client/frame), in a REAL browser.
//
// The plain preview fetches nothing of them; shown, the document stays the scroll viewport, nothing is cut off at any
// width, and axe finds nothing, light and dark. Neovim's answer is played by POSTing the list it would send;
// TESTS/sheets/mdview-bindings-live.sheet.lua has the real one.
//
//   node TESTS/browser/frame.e2e.mjs       (needs `npm run build:go`, `npm run build`, chromium)
//
// Exit 0 = passed, 1 = failed, 77 = a prerequisite is missing (a reported skip, never a green run).
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { startRelay } from './relay.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const exe = resolve(
  root,
  'native/server',
  process.platform === 'win32' ? 'mdview-server.exe' : 'mdview-server',
);
const webRoot = resolve(root, 'dist/client');
const SKIP = 77;

let relay; // started below; a skip after that must not leave it running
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
const key = 'e2e/frame.md';
const doc = ['# Frame', ''];
for (let i = 1; i <= 20; i++) doc.push(`## Part ${i}`, '', 'Some text to scroll through.', '');
doc.push('last paragraph', '');

const item = (id, group, label, kind, value, more = {}) => ({
  id,
  group,
  label,
  kind,
  value,
  ...more,
});
const settings = {
  items: [
    item('browser.theme', 'appearance', 'Style', 'choice', 'github', {
      values: ['github', 'plain'],
      hint: 'How the document looks',
      command: 'theme',
    }),
    item('browser.zoom', 'appearance', 'Text size', 'number', 1, {
      min: 0.5,
      max: 3,
      step: 0.1,
      command: 'zoom',
      changed: true,
    }),
    item('reveal', 'reading', 'Show private blocks', 'switch', false, { command: 'reveal' }),
    item('edit_blocks', 'writing', 'Edit in the page', 'switch', true, { command: 'edit' }),
    item('pin', 'files', 'Hold this document', 'switch', false, { command: 'pin' }),
    item('follow', 'presenting', 'Scroll along', 'switch', true, { command: 'sync' }),
    item('browser.display_lang', 'language', 'Show in', 'text', 'off', { values: ['off', 'fr'] }),
    item('browser.images', 'reading', 'Pictures', 'choice', 'off', {
      values: ['inline', 'off'],
      fromConfig: true,
    }),
  ],
  actions: [
    { id: 'lang.open', group: 'language', label: 'Open a tab', command: 'lang open', args: ['fr'] },
    { id: 'refresh', group: 'session', label: 'Bring up to date', command: 'refresh' },
  ],
  locked: [{ id: 'server_port', why: 'is settled before the page exists' }],
};
const groups = [
  {
    id: 1,
    nr: 1,
    current: true,
    buffers: [
      { id: 1, name: 'frame.md', md: true, current: true },
      { id: 2, name: 'other.md', md: true, modified: true, current: false },
    ],
  },
];

relay = await startRelay({
  name: 'frame.e2e',
  exe,
  args: ['--token', token, '--web-root', webRoot, '--open=false'],
});
const base = relay.base;

const failures = [];
const check = (cond, msg) => {
  console.log(`${cond ? '  ok   ' : '  FAIL '}${msg}`);
  if (!cond) failures.push(msg);
};
const post = (route, body) =>
  fetch(`${base}/${route}?key=${encodeURIComponent(key)}&token=${token}`, { method: 'POST', body });
const control = fields => post('control', JSON.stringify(fields));
const axe = readFileSync(createRequire(import.meta.url).resolve('axe-core/axe.min.js'), 'utf8');

let browser;
try {
  try {
    browser = await chromium.launch();
  } catch (e) {
    skip(`no chromium for playwright-core: ${String(e).split('\n')[0]}`);
  }
  await post('update', doc.join('\n'));
  const context = await browser.newContext({
    colorScheme: 'light',
    viewport: { width: 1300, height: 800 },
  });
  const page = await context.newPage();
  const errors = [];
  const fetched = [];
  const asked = [];
  page.on('pageerror', e => errors.push(String(e)));
  page.on('request', r => {
    fetched.push(r.url());
    if (r.url().includes('/nav?')) asked.push(r.postData());
  });
  const until = async (fn, msg, arg = null) => {
    const ok = await page.waitForFunction(fn, arg, { timeout: 8000 }).then(
      () => true,
      () => false,
    );
    check(ok, msg);
  };
  const scan = async (what, part = 'html') => {
    await page.evaluate(axe);
    const found = await page.evaluate(async selector => {
      const result = await window.axe.run(selector, { resultTypes: ['violations'] });
      return result.violations.map(
        v => `${v.id}: ${v.nodes.map(n => n.target.join(' ')).join(', ')}`,
      );
    }, part);
    check(found.length === 0, `axe finds nothing: ${what} ${found.join(' | ')}`);
  };
  // All of a control lies in the window, and nothing lies over its middle.
  const reachable = () =>
    page.evaluate(() => {
      const parts = '#mdview-frame-head, #mdf-rail, #mdf-docbar';
      return Array.from(document.querySelectorAll(parts))
        .flatMap(part => Array.from(part.querySelectorAll('button')))
        .filter(b => b.checkVisibility() && !b.closest('[role=menu]'))
        .filter(b => {
          const r = b.getBoundingClientRect();
          const over = document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2);
          return r.left < 0 || r.right > innerWidth || !b.contains(over);
        })
        .map(b => b.textContent || b.ariaLabel);
    });

  await page.goto(`${base}/?key=${encodeURIComponent(key)}&token=${token}&theme=github&nav=1`);
  await until(() => document.body.innerText.includes('last paragraph'), 'the plain preview');
  await control({ groups });
  await page.waitForSelector('#mdview-groupbar .mdview-controls-button');
  const before = fetched.length;
  check(!(await page.$('#mdf-rail')), 'has no controls');
  await scan('the button of the plain preview', '.mdview-controls-button');

  await page.evaluate(() => (document.getElementById('mdview-root').scrollTop = 400));
  await page.click('.mdview-controls-button');
  await page.waitForSelector('#mdf-status');
  check(
    fetched.slice(before).some(url => url.endsWith('.css')),
    'the controls are fetched when they are shown',
  );
  await until(
    () => document.getElementById('mdview-root').scrollTop === 400,
    'the document stays where it was',
  );
  check(
    asked.includes('mdview-set:browser.controls=true') && asked.includes('mdview-set:list'),
    'Neovim is told, and asked for the settings',
  );
  await control({ settings });
  await until(
    () => document.getElementById('mdf-status').textContent.includes('Neovim connected'),
    'its answer fills the controls',
  );
  await until(
    () =>
      document.querySelector('#mdf-outline [aria-current]')?.textContent.startsWith('Part') &&
      document.querySelectorAll('.mdf-heading').length === 21,
    'the outline shows where the page is',
  );
  await page.click('.mdf-heading:has-text("Part 15")');
  await until(() => {
    const h = [...document.querySelectorAll('h2')].find(e => e.textContent === 'Part 15');
    const root = document.getElementById('mdview-root').getBoundingClientRect();
    return Math.abs(h.getBoundingClientRect().top - root.top) < 40;
  }, 'a click there scrolls to it');
  await scan('all controls, light');

  for (const panel of ['Files', 'Write', 'Present', 'Language', 'Session']) {
    await page.click(`#mdf-rail button:has-text("${panel}")`);
    await scan(`side bar ${panel}`);
  }
  await page.click('#mdf-rail button:has-text("Options")');
  await scan('options');
  await page.click('.mdf-group:has-text("Only in the config")');
  await scan('options of the config');
  await page.keyboard.press('Escape');
  check(!(await page.$('#mdf-options')), 'Escape closes the options');

  await page.keyboard.press('Control+k');
  await scan('commands');
  await page.keyboard.type('private');
  await page.keyboard.press('Enter');
  await until(() => !document.getElementById('mdf-palette'), 'Enter runs a command and closes');
  check(asked.at(-1) === 'mdview-set:reveal=true', 'which asks Neovim');

  await control({ theme: 'github-dark' });
  await until(() => document.documentElement.dataset.theme === 'dark', 'dark');
  await scan('all controls, dark');
  await page.keyboard.press('Control+k');
  await scan('commands, dark');
  await page.keyboard.press('Escape');

  for (const [width, height] of [
    [1300, 800],
    [900, 700],
    [390, 760],
    [320, 560],
  ]) {
    await page.setViewportSize({ width, height });
    await page.waitForTimeout(150);
    check(
      await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
      `nothing wider than the window at ${width}`,
    );
    const hidden = await reachable();
    check(hidden.length === 0, `every control can be reached at ${width} ${hidden.join(', ')}`);
  }
  await page.click('#mdf-rail button[title="View"]');
  check(
    await page.evaluate(() => {
      const r = document.getElementById('mdf-side').getBoundingClientRect();
      const top = document.elementFromPoint(r.x + r.width / 2, r.y + 10);
      return document.getElementById('mdf-side').contains(top);
    }),
    'on a phone the side bar lies over the document',
  );
  await scan('phone, side bar open');
  await page.keyboard.press('Escape');
  await until(
    () => document.getElementById('mdf-side').hidden && document.activeElement.title === 'View',
    'Escape closes it, the focus goes back',
  );

  await page.setViewportSize({ width: 1300, height: 800 });
  await page.click('#mdview-frame-head [aria-label="Hide all controls"]');
  await until(
    () =>
      !document.getElementById('mdf-rail') &&
      document.activeElement.matches('#mdview-groupbar .mdview-controls-button') &&
      document.querySelector('body > .mdview-copy-button'),
    'and the plain preview is back',
  );
  await control({ groups: false });
  await until(
    () => document.querySelector('body > .mdview-controls-button')?.checkVisibility(),
    'without a group bar the button stands at the edge',
  );
  check(
    await page.evaluate(() => {
      const boxes = ['.mdview-copy-button', '.mdview-view-switch', '.mdview-controls-button'].map(
        s => document.querySelector(s).getBoundingClientRect(),
      );
      return boxes[0].right < boxes[1].left && boxes[1].right < boxes[2].left;
    }),
    'beside the others',
  );
  await control({ controls: true });
  await until(() => document.getElementById('mdf-rail'), 'Neovim can show them too');
  await page.reload();
  await until(() => document.getElementById('mdf-rail'), 'and a reload keeps them');
  check(errors.length === 0, `no error in the page ${errors.join('; ')}`);
} catch (e) {
  failures.push(String(e));
  console.log(`  FAIL ${e}`);
} finally {
  await browser?.close();
  relay.kill();
}

if (failures.length) {
  console.log(`FAILED: ${failures.length} check(s)`);
  process.exit(1);
}
console.log('PASSED');
