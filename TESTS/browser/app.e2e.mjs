// TESTS/browser/app.e2e.mjs -- tier 3: the local app (`mdview-server --app`), no Neovim, in a REAL browser.
//
// The start page, a folder and files opened through the dialog, a file changed on disk, an edit and a tick that
// reach the file, a link in a tab of its own, settings that outlive the process, a second start that finds the first.
// axe finds nothing on the start page, in the dialog and beside a document.
//
//   node TESTS/browser/app.e2e.mjs       (needs `npm run build:go`, `npm run build`, chromium)
//   MDVIEW_E2E_APP=native/server/mdview node TESTS/browser/app.e2e.mjs       (the single program, `npm run build:app`)
//
// Exit 0 = passed, 1 = failed, 77 = a prerequisite is missing (a reported skip, never a green run).
import { execFile } from 'node:child_process';
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { startRelay } from './relay.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const single = process.env.MDVIEW_E2E_APP;
const exe = resolve(
  root,
  single ?? `native/server/${process.platform === 'win32' ? 'mdview-server.exe' : 'mdview-server'}`,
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

const failures = [];
const check = (cond, msg) => {
  console.log(`${cond ? '  ok   ' : '  FAIL '}${msg}`);
  if (!cond) failures.push(msg);
};
const axe = readFileSync(createRequire(import.meta.url).resolve('axe-core/axe.min.js'), 'utf8');
const shots = process.env.MDVIEW_E2E_OUT;

const dir = realpathSync(mkdtempSync(join(tmpdir(), 'mdview-app-')));
const notes = join(dir, 'notes');
const config = join(dir, 'config');
mkdirSync(join(notes, 'sub'), { recursive: true });
const one = join(notes, 'one.md');
writeFileSync(
  one,
  '# One\n\n- [ ] a task\n\nA paragraph.\n\n[next](sub/next.md) [out](../outside.md)\n',
);
writeFileSync(join(notes, 'two.md'), '# Two\n\nThe second file.\n');
writeFileSync(join(notes, 'sub', 'next.md'), '# Next\n\nThe linked file.\n');
writeFileSync(join(dir, 'outside.md'), '# Outside\n');
writeFileSync(join(notes, 'code.js'), 'not listed');

const flags = [
  ...(single ? [] : ['--app', '--web-root', webRoot]),
  '--open=false',
  '--config-dir',
  config,
];
async function start(...paths) {
  relay = await startRelay({ name: 'app.e2e', exe, args: [...flags, ...paths] });
  let said = '';
  let known = false;
  const address = new Promise(done => {
    relay.stdout.on('data', chunk => {
      said += chunk;
      const found = /^preview: (\S+)$/m.exec(said);
      if (!found) return;
      known = true;
      done(found[1]);
    });
  });
  // The first lines may be gone before this listens: a second start asks the running one.
  const later = new Promise(done => setTimeout(done, 1000)).then(() =>
    known ? address : second(),
  );
  return Promise.race([address, later]);
}
async function second(...paths) {
  const { stdout } = await promisify(execFile)(exe, [...flags, ...paths]);
  return /^already running: (\S+)$/m.exec(stdout)?.[1];
}

let browser;
try {
  const first = await start();
  try {
    browser = await chromium.launch();
  } catch (e) {
    skip(`no chromium for playwright-core: ${String(e).split('\n')[0]}`);
  }
  const context = await browser.newContext({ viewport: { width: 1300, height: 800 } });
  const errors = [];
  context.on('page', p => p.on('pageerror', e => errors.push(String(e))));
  const page = await context.newPage();
  const until = async (fn, msg, arg = null, on = page) => {
    const ok = await on.waitForFunction(fn, arg, { timeout: 8000 }).then(
      () => true,
      () => false,
    );
    check(ok, msg);
  };
  const heading = (text, msg, on = page) =>
    until(t => document.querySelector('#mdview-root h1')?.textContent === t, msg, text, on);
  const button = name => page.getByRole('button', { name, exact: true });
  // (What the renderer makes of a document is not this script's matter.)
  const audit = async what => {
    if (!(await page.evaluate(() => 'axe' in window))) await page.evaluate(axe);
    const found = await page.evaluate(async () =>
      (
        await window.axe.run(
          { exclude: ['#mdview-root > :not(#mda-start)', '#mdview-link-hover'] },
          { resultTypes: ['violations'] },
        )
      ).violations.map(v => `${v.id}: ${v.nodes.map(n => n.target).join(' | ')}`),
    );
    check(
      found.length === 0,
      `axe: ${what}${found.length ? `\n         ${found.join('\n         ')}` : ''}`,
    );
  };
  const shot = name => shots && page.screenshot({ path: join(shots, `app-${name}.png`) });

  console.log('the start page');
  await page.goto(first);
  await heading('Read and write Markdown', 'without a file the start page shows');
  await until(
    () => document.querySelector('#mdf-status')?.textContent.includes('mdview is running'),
    'the frame is there and answered',
  );
  const words = await page.evaluate(() => document.body.innerText);
  check(!/neovim|:MDView/i.test(words), 'nothing on it speaks of Neovim');
  check(
    (await page.locator('#mdf-rail button').allInnerTexts()).join() ===
      'Files,View,Write,Session,Options,Icons only',
    'only the panels that work without Neovim',
  );
  check(
    !(await page.getByRole('button', { name: 'Hide all controls' }).count()),
    'the controls cannot be hidden',
  );
  await audit('the start page');
  await shot('start');

  console.log('opening');
  await page.locator('#mda-start').getByRole('button', { name: 'Open a folder' }).click();
  await page.waitForSelector('#mda-dialog[open]');
  await page.fill('#mda-path', notes);
  await page.keyboard.press('Enter');
  await until(
    n =>
      document.querySelector('#mda-path')?.value === n &&
      document.querySelector('.mda-list')?.textContent.includes('sub'),
    'the dialog lists the folder',
    notes,
  );
  await audit('the dialog');
  await shot('dialog');
  await button('Open this folder').click();
  await until(
    () => document.querySelector('#mda-start h2')?.textContent === 'notes',
    'the folder is on the start page',
  );
  check(!(await page.locator('#mda-dialog').count()), 'the dialog is closed');
  await page.locator('#mda-start').getByRole('button', { name: 'one.md' }).click();
  await heading('One', 'a file of it opens');
  check((await page.title()) === 'one.md · mdview', 'the title names it');
  await page.locator('#mdf-rail').getByRole('button', { name: 'Files' }).click();
  const files = await page.locator('#mdf-side .mdf-file').allInnerTexts();
  check(files.join() === 'one.md,one.md,sub/next.md,two.md', `the side bar: ${files}`);
  await page.locator('#mdf-side').getByRole('button', { name: 'two.md' }).click();
  await heading('Two', 'and another one');
  check((await page.locator('#mdview-groupbar .mdview-bufitem').count()) === 2, 'the bar has both');
  await until(
    () =>
      document.querySelector('.mdf-path b')?.textContent === 'two.md' &&
      document.querySelector('.mdf-headings')?.textContent === 'Two',
    'the head and the outline are about it',
  );
  await audit('beside a document');
  await shot('document');

  console.log('live, and back into the file');
  writeFileSync(join(notes, 'two.md'), '# Two, changed\n');
  await heading('Two, changed', 'a change on disk shows');
  await page
    .locator('#mdview-groupbar')
    .getByRole('button', { name: 'one.md', exact: true })
    .click();
  await heading('One', 'the bar switches');
  await page.locator('#mdview-root input[type=checkbox]').check();
  const has = async (text, msg) => {
    let ok = false;
    for (let i = 0; i < 50 && !(ok = readFileSync(one, 'utf8').includes(text)); i++)
      await page.waitForTimeout(100);
    check(ok, msg);
  };
  await has('- [x] a task', 'a tick is in the file');
  await page.locator('#mdf-docbar').getByRole('button', { name: 'Edit', exact: true }).click();
  await until(
    () => document.querySelector('#mdview-root.mdview-edit') !== null,
    'Edit switches on',
  );
  await page.getByText('A paragraph.').click();
  await page.locator('#mdview-root textarea').fill('A better paragraph.');
  await page.locator('#mdview-root textarea').press('Control+Enter');
  await has('\nA better paragraph.\n', 'an edit is in the file');
  await page.locator('#mdf-docbar').getByRole('button', { name: 'Edit', exact: true }).click();
  await until(() => document.querySelector('#mdview-root.mdview-edit') === null, 'and off');

  console.log('links');
  const [tab] = await Promise.all([
    context.waitForEvent('page'),
    page.getByRole('link', { name: 'next' }).click({ modifiers: ['ControlOrMeta'] }),
  ]);
  await heading('Next', 'Ctrl+click: the linked file in a tab of its own', tab);
  await heading('One', 'this tab stays');
  await tab.reload();
  await heading('Next', 'a reload keeps it', tab);
  await page.getByRole('link', { name: 'out' }).click();
  await until(
    () =>
      document.querySelector('.mdview-toast')?.textContent.includes('not in a folder you opened'),
    'a link out of the folder is refused',
  );
  await heading('One', 'and nothing else shows');
  await page.getByRole('link', { name: 'next' }).click();
  await heading('Next', 'a click follows the link here');
  await page.goBack();
  await heading('One', 'Back goes back');

  console.log('settings and the second start');
  await page.keyboard.press('Control+k');
  await page.keyboard.type('light or dark');
  await page.getByRole('option', { name: /: dark/i }).click();
  await until(
    () => document.documentElement.dataset.theme === 'dark',
    'the palette sets a setting',
  );
  await until(
    () => document.documentElement.dataset.theme === 'dark',
    'the other tab follows',
    null,
    tab,
  );
  await page.waitForTimeout(300);
  await audit('dark');
  await shot('dark');
  const other = await second(join(notes, 'two.md'));
  check(
    other?.startsWith(`http://localhost:${relay.port}/`),
    'a second start finds the running one',
  );
  await tab.goto(other);
  await heading('Two, changed', 'and shows what it was given', tab);
  await page.setViewportSize({ width: 390, height: 780 });
  await page.waitForTimeout(200);
  check(
    await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
    'nothing is cut off on a phone',
  );

  console.log('a new process');
  await page.setViewportSize({ width: 1300, height: 800 });
  await page.keyboard.press('Control+k');
  await page.keyboard.type('stop mdview');
  relay.expectEnd();
  await page.keyboard.press('Enter');
  const ended = () => !existsSync(join(config, 'running.json'));
  for (let i = 0; i < 50 && !ended(); i++) await new Promise(r => setTimeout(r, 100));
  check(ended(), '"Stop mdview" ends it');
  relay.kill();
  const fresh = await context.newPage();
  await fresh.goto(await start(one));
  await heading('One', 'a file on the command line opens at once', fresh);
  await until(
    () => document.documentElement.dataset.theme === 'dark',
    'the setting was kept',
    null,
    fresh,
  );
  await fresh.locator('#mdview-groupbar .mdview-tab-close').click();
  await until(
    () => document.querySelector('#mda-start')?.textContent.includes('two.md'),
    'closing it: the start page with the recent files',
    null,
    fresh,
  );
  relay.kill();
  for (let i = 0; i < 50 && !ended(); i++) await new Promise(r => setTimeout(r, 100));
  const before = Date.now();
  await start('--idle-timeout', '2');
  relay.expectEnd();
  for (let i = 0; i < 80 && !ended(); i++) await new Promise(r => setTimeout(r, 100));
  check(ended() && Date.now() - before >= 2000, 'without a tab it ends by itself');
  check(
    errors.length === 0,
    `no error in the page${errors.length ? `: ${errors.join('; ')}` : ''}`,
  );
} catch (e) {
  check(false, String(e.stack ?? e));
} finally {
  await browser?.close();
  relay?.kill();
  rmSync(dir, { recursive: true, force: true });
}
console.log(failures.length ? `\n${failures.length} failed` : '\nall passed');
process.exit(failures.length ? 1 : 0);
