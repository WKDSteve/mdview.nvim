// TESTS/browser/settings.e2e.mjs -- tier 3: settings changed while a tab is open, in a REAL browser.
//
// Every option a tab used to know only from its URL is changed by a control, without a reload: the theme (one
// stylesheet replaced, nothing of the old one left), the code colors, how links open, and whether check boxes can be
// ticked. A reload keeps them. The Neovim side (mdview.core.settings) is TESTS/nvim/settings_spec.lua; this script
// plays it by POSTing the controls.
//
//   node TESTS/browser/settings.e2e.mjs       (needs `npm run build:go`, `npm run build`, chromium)
//
// Exit 0 = passed, 1 = failed, 77 = a prerequisite is missing (a reported skip, never a green run).
import { existsSync } from 'node:fs';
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
const key = 'e2e/settings.md';
const doc = [
  '# Settings',
  '',
  '- [ ] a task',
  '',
  '[web](https://example.com) and [other](other.md)',
  '',
  '```js',
  'const answer = 42;',
  '```',
  '',
  'last paragraph',
  '',
].join('\n');

relay = await startRelay({
  name: 'settings.e2e',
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

let browser;
try {
  try {
    browser = await chromium.launch();
  } catch (e) {
    skip(`no chromium for playwright-core: ${String(e).split('\n')[0]}`);
  }
  await post('update', doc);
  const page = await browser.newPage({ colorScheme: 'light' });
  const errors = [];
  page.on('pageerror', e => errors.push(String(e)));
  const until = async (fn, msg) => {
    const ok = await page.waitForFunction(fn, null, { timeout: 8000 }).then(
      () => true,
      () => false,
    );
    check(ok, msg);
  };
  const ready = () =>
    page.waitForFunction(() => document.body.innerText.includes('last paragraph'), null, {
      timeout: 15000,
    });
  await page.goto(`${base}/?key=${encodeURIComponent(key)}&token=${token}&theme=github&nav=1`);
  await ready();
  await until(
    () => getComputedStyle(document.body).backgroundColor === 'rgb(255, 255, 255)',
    'the page opens in the GitHub look',
  );
  await until(() => document.querySelector('pre .hljs-keyword'), 'code is colored by highlight.js');
  await page.evaluate(() => (window.__sameDocument = true));

  await control({ theme: 'tokyonight' });
  await until(
    () => getComputedStyle(document.body).backgroundColor === 'rgb(26, 27, 38)',
    'a theme control changes the look',
  );
  await control({ theme: 'github' });
  await until(
    () => getComputedStyle(document.body).backgroundColor === 'rgb(255, 255, 255)',
    'and back: nothing of the old theme stays',
  );
  await control({ theme: 'nvim_ffffff_102030' + '_405060'.repeat(9) });
  await until(
    () => getComputedStyle(document.body).backgroundColor === 'rgb(16, 32, 48)',
    'a Neovim palette applies live',
  );
  await control({ theme: 'plain-dark' });
  await until(
    () => getComputedStyle(document.body).backgroundColor === 'rgb(26, 26, 26)',
    'a pinned dark theme replaces the palette',
  );
  check(
    (await page.evaluate(() => document.querySelectorAll('#mdview-theme').length)) === 1,
    'one theme stylesheet is left',
  );

  await control({ highlighter: 'none' });
  await until(() => !document.querySelector('pre .hljs-keyword'), 'code colors go off');
  await control({ highlighter: 'shiki' });
  await until(() => document.querySelector('pre span[style*="color"]'), 'and on with Shiki');

  await control({ externalLinks: 'same_tab' });
  await until(
    () => !document.querySelector('a[href="https://example.com"]').hasAttribute('target'),
    'web links open in the same tab',
  );
  await control({ syncCheckboxes: false });
  await until(
    () => document.querySelector('li > input[type=checkbox]').disabled,
    'check boxes become read-only',
  );
  check(await page.evaluate(() => window.__sameDocument === true), 'all of it without a reload');

  await control({ linkClick: 'new_tab' });
  // The next control is applied after it: once its effect shows, so does this one's.
  await control({ zoom: 1.5 });
  await until(
    () => document.getElementById('mdview-root').style.fontSize === '24px',
    'the controls arrive in order',
  );
  const nav = page.waitForRequest(r => r.url().includes('/nav?') && r.postData() === 'other.md');
  await page.click('a[href="other.md"]');
  check((await nav).url().includes('intent=new'), 'a document link asks for a tab of its own');

  await page.reload();
  await ready();
  await until(
    () =>
      getComputedStyle(document.body).backgroundColor === 'rgb(26, 26, 26)' &&
      document.querySelector('li > input[type=checkbox]').disabled &&
      document.querySelector('pre span[style*="color"]'),
    'a reload keeps what was changed',
  );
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
