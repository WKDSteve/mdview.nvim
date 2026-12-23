// TESTS/browser/tab_bar.e2e.mjs -- tier 3: the bar of Neovim tabs in a REAL browser.
//
// The way relay <-> tab for :MDView tabbar: a tab opened with ?tabbar=1&nav=1 asks for the list over /nav
// ("mdview-tab:refresh") once its socket is up, a `tabs` control shows the bar above the document (which keeps the
// rest of the height as its scroll viewport), a click on another tab sends "mdview-tab:<handle>" to /nav without
// moving the bar by itself, the next list from Neovim moves it, and `tabs: false` removes it. The Neovim side
// (mdview.core.tab_bar) is covered by TESTS/nvim/tab_bar_spec.lua; this script plays it by POSTing the controls as
// lua/mdview/adapter/ws_client.lua's send_control does and draining /nav as the inbound poll does.
//
//   node TESTS/browser/tab_bar.e2e.mjs        (needs `npm run build:go`, `npm run build`, chromium)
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
const port = 43500 + Math.floor(Math.random() * 400);
const key = 'e2e/tabbar.md';
const base = `http://127.0.0.1:${port}`;
const lines = ['# Tab bar', ''];
for (let i = 1; i <= 80; i++) lines.push(`paragraph ${i}`, '');
lines.push('last paragraph', '');
const doc = lines.join('\n');

relay = spawn(
  exe,
  ['--port', String(port), '--token', token, '--web-root', webRoot, '--open=false'],
  { stdio: ['ignore', 'ignore', 'ignore'] },
);

const failures = [];
const check = (cond, msg) => {
  console.log(`${cond ? '  ok   ' : '  FAIL '}${msg}`);
  if (!cond) failures.push(msg);
};
const update = body =>
  fetch(`${base}/update?key=${encodeURIComponent(key)}&token=${token}`, { method: 'POST', body });
const control = fields =>
  fetch(`${base}/control?key=${encodeURIComponent(key)}&token=${token}`, {
    method: 'POST',
    body: JSON.stringify(fields),
  });
// Drain /nav as the inbound poll of Neovim does, until `want` is among the hrefs.
const navSeen = [];
const waitNav = async (want, ms = 5000) => {
  const till = Date.now() + ms;
  while (Date.now() < till) {
    const res = await fetch(`${base}/nav?token=${token}`);
    const body = (await res.text()).trim();
    if (body && body !== 'null') {
      for (const r of JSON.parse(body)) navSeen.push(r);
    }
    if (navSeen.some(r => r.href === want && r.key === key)) return true;
    await new Promise(r => setTimeout(r, 50));
  }
  return false;
};
const tabs = currentId => [
  { id: 1, nr: 1, name: 'README.md', md: true, current: currentId === 1 },
  { id: 7, nr: 2, name: 'notes.md', md: true, current: currentId === 7 },
  { id: 9, nr: 3, name: 'term://bash', md: false, current: currentId === 9 },
];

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

  await update(doc);
  const page = await browser.newPage({ viewport: { width: 900, height: 600 } });
  await page.goto(`${base}/?key=${encodeURIComponent(key)}&token=${token}&tabbar=1&nav=1`);
  await page.waitForFunction(() => document.body.innerText.includes('last paragraph'), null, {
    timeout: 15000,
  });

  check(await waitNav('mdview-tab:refresh'), 'a loaded tab asks Neovim for the list over /nav');
  check(
    (await page.evaluate(() => document.getElementById('mdview-tabbar'))) === null,
    'no bar before Neovim sent a list',
  );

  await control({ tabs: tabs(7) });
  await page.waitForFunction(
    () => document.querySelectorAll('#mdview-tabbar button').length === 3,
    null,
    { timeout: 5000 },
  );
  const shown = await page.evaluate(() =>
    [...document.querySelectorAll('#mdview-tabbar button')].map(b => ({
      text: b.textContent,
      current: b.getAttribute('aria-current'),
    })),
  );
  check(
    JSON.stringify(shown.map(s => s.text)) ===
      JSON.stringify(['1 README.md', '2 notes.md', '3 term://bash']),
    `the bar shows number and name of each tab (${JSON.stringify(shown.map(s => s.text))})`,
  );
  check(shown[1].current === 'true', 'the tab Neovim is in is the current one');

  const layout = await page.evaluate(() => {
    const bar = document.getElementById('mdview-tabbar').getBoundingClientRect();
    const rootEl = document.getElementById('mdview-root');
    const r = rootEl.getBoundingClientRect();
    rootEl.scrollTop = rootEl.scrollHeight;
    return {
      barTop: bar.top,
      barBottom: bar.bottom,
      rootTop: r.top,
      rootBottom: r.bottom,
      scrolled: rootEl.scrollTop > 0,
      bodyScroll: document.scrollingElement.scrollHeight - document.scrollingElement.clientHeight,
    };
  });
  check(
    layout.barTop === 0 && layout.barBottom > 0,
    `the bar sits at the top (${layout.barTop}..${layout.barBottom})`,
  );
  check(
    Math.abs(layout.rootTop - layout.barBottom) < 1 && Math.abs(layout.rootBottom - 600) < 1,
    `the document takes the rest of the height (${layout.rootTop}..${layout.rootBottom})`,
  );
  check(
    layout.scrolled && layout.bodyScroll <= 0,
    'the document still scrolls itself, the page does not',
  );

  mkdirSync(outDir, { recursive: true });
  await page.evaluate(() => {
    document.getElementById('mdview-root').scrollTop = 0;
  });
  await page.screenshot({ path: resolve(outDir, 'tab_bar.png') });
  console.log(`screenshot: ${resolve(outDir, 'tab_bar.png')}`);

  await page.click('#mdview-tabbar button[data-tab="9"]');
  check(await waitNav('mdview-tab:9'), 'a click on another tab sends its handle to /nav');
  check(
    (await page.evaluate(() =>
      document
        .querySelector('#mdview-tabbar button[aria-current="true"]')
        ?.getAttribute('data-tab'),
    )) === '7',
    'the bar does not move by itself',
  );
  await page.click('#mdview-tabbar button[data-tab="7"]');
  await new Promise(r => setTimeout(r, 300));
  await waitNav('__none__', 300);
  check(!navSeen.some(r => r.href === 'mdview-tab:7'), 'a click on the current tab sends nothing');

  await control({ tabs: tabs(9) });
  await page.waitForFunction(
    () =>
      document
        .querySelector('#mdview-tabbar button[aria-current="true"]')
        ?.getAttribute('data-tab') === '9',
    null,
    { timeout: 5000 },
  );
  check(true, 'the next list from Neovim moves the current tab');

  // The buffer bar and the group bar (:MDView bufferbar, :MDView groupbar):
  // under the tab bar, in that order, the document still taking the rest.
  const buf = (id, name, current, modified = false) => ({ id, name, md: true, modified, current });
  await control({
    tabs: tabs(9),
    buffers: [buf(1, 'README.md', false), buf(4, 'notes.md', true, true)],
    groups: [
      { id: 1, nr: 1, current: false, buffers: [buf(1, 'README.md', true)] },
      {
        id: 9,
        nr: 2,
        current: true,
        buffers: [buf(4, 'notes.md', true, true), buf(1, 'README.md', false)],
      },
    ],
  });
  await page.waitForFunction(() => document.getElementById('mdview-groupbar') !== null, null, {
    timeout: 5000,
  });
  const stack = await page.evaluate(() => {
    const box = id => document.getElementById(id).getBoundingClientRect();
    const rootEl = document.getElementById('mdview-root');
    rootEl.scrollTop = rootEl.scrollHeight;
    return {
      order: [...document.body.children].filter(e => e.id).map(e => e.id),
      tabs: box('mdview-tabbar'),
      buffers: box('mdview-bufferbar'),
      groups: box('mdview-groupbar'),
      root: box('mdview-root'),
      scrolled: rootEl.scrollTop > 0,
      bodyScroll: document.scrollingElement.scrollHeight - document.scrollingElement.clientHeight,
    };
  });
  check(
    stack.order.slice(0, 4).join(',') ===
      'mdview-tabbar,mdview-bufferbar,mdview-groupbar,mdview-root',
    `the bars stack tabs, buffers, groups above the document (${stack.order.join(',')})`,
  );
  check(
    Math.abs(stack.buffers.top - stack.tabs.bottom) < 1 &&
      Math.abs(stack.groups.top - stack.buffers.bottom) < 1 &&
      Math.abs(stack.root.top - stack.groups.bottom) < 1 &&
      Math.abs(stack.root.bottom - 600) < 1,
    `each bar sits under the one before, the document takes the rest (${stack.root.top}..${stack.root.bottom})`,
  );
  check(
    stack.scrolled && stack.bodyScroll <= 0,
    'with three bars the document still scrolls itself',
  );
  await page.evaluate(() => {
    document.getElementById('mdview-root').scrollTop = 0;
  });
  await page.screenshot({ path: resolve(outDir, 'buffer_group_bars.png') });
  console.log(`screenshot: ${resolve(outDir, 'buffer_group_bars.png')}`);

  await page.click('#mdview-bufferbar button[data-buf="1"]');
  check(await waitNav('mdview-tab:b1'), 'a click in the buffer bar sends the buffer to /nav');
  await page.click('#mdview-groupbar [data-tab="1"] button[data-buf="1"]');
  check(await waitNav('mdview-tab:1/1'), 'a click in the group bar sends tab and buffer to /nav');
  await page.click('#mdview-groupbar [data-tab="1"] .mdview-tabgroup-nr');
  check(await waitNav('mdview-tab:1'), 'a click on the number of a group sends its tab');
  // Ctrl+ArrowRight: the next buffer of the current tab (9), after notes.md.
  await page.keyboard.press('Control+ArrowRight');
  check(
    await waitNav('mdview-tab:9/1'),
    'Ctrl+ArrowRight asks for the next buffer of the current tab',
  );

  // The × next to a buffer: a saved one closes at once, one with unsaved
  // changes only after a second click ("Discard?").
  await page.click('#mdview-bufferbar .mdview-bufitem[data-buf="1"] .mdview-tab-close');
  check(await waitNav('mdview-tab:close:1'), 'the × of a saved buffer sends close to /nav');
  const discardSel = '#mdview-bufferbar .mdview-bufitem[data-buf="4"] .mdview-tab-close';
  await page.click(discardSel);
  await waitNav('__none__', 300);
  check(
    !navSeen.some(r => r.href === 'mdview-tab:discard:4') &&
      (await page.textContent(discardSel)) === 'Discard?',
    'the × of a modified buffer first asks "Discard?" and sends nothing',
  );
  await page.click(discardSel);
  check(await waitNav('mdview-tab:discard:4'), 'the second click sends discard to /nav');

  // The file dialog (the explorer icon of the group bar): a plain click opens the file and closes the list, a click
  // with Shift held opens it in the background, one with Ctrl shows it; both leave the list open.
  await page.click('#mdview-groupbar [data-href="mdview-tab:files"]');
  check(await waitNav('mdview-tab:files'), 'the explorer icon asks Neovim for the files');
  await control({ files: { cwd: '~/proj', list: ['a.md', 'docs/b.md'], truncated: false } });
  await page.waitForSelector('#mdview-filepicker[open]', { timeout: 5000 });
  await page.click('#mdview-filepicker button.mdview-filepicker-file[data-path="a.md"]', {
    modifiers: ['Shift'],
  });
  check(
    await waitNav('mdview-tab:open:a.md:bg'),
    'a Shift+click asks for the file in the background',
  );
  check(
    await page.evaluate(() => document.getElementById('mdview-filepicker')?.open === true),
    'the file dialog is still open after a Shift+click',
  );
  check(
    await page.evaluate(
      () => !!document.querySelector('#mdview-filepicker li.mdview-filepicker-opened'),
    ),
    'the row that was opened is marked',
  );
  await page.click(
    '#mdview-filepicker button[data-path="docs%2Fb.md"][data-where="split"]'.replace('%2F', '/'),
    {
      modifiers: ['Control'],
    },
  );
  check(
    await waitNav('mdview-tab:open:docs%2Fb.md:split'),
    'a Ctrl+click on the Split button opens it in a split',
  );
  check(
    await page.evaluate(() => document.getElementById('mdview-filepicker')?.open === true),
    'the file dialog is still open after a Ctrl+click',
  );
  await page.click('#mdview-filepicker button.mdview-filepicker-file[data-path="docs/b.md"]');
  check(await waitNav('mdview-tab:open:docs%2Fb.md'), 'a plain click sends the file to /nav');
  check(
    await page.evaluate(() => document.getElementById('mdview-filepicker')?.open !== true),
    'a plain click closes the file dialog',
  );

  // "Open in a new Neovim buffer" in the Copy menu: the selected source lines.
  await page.evaluate(() => {
    const p = [...document.querySelectorAll('#mdview-root p')].find(
      el => el.textContent === 'paragraph 2',
    );
    const range = document.createRange();
    range.selectNodeContents(p);
    const sel = document.getSelection();
    sel.removeAllRanges();
    sel.addRange(range);
  });
  await page.click('.mdview-copy-button');
  await page.click('.mdview-copy-menu [data-action="new-buffer"]');
  // "# Tab bar", "", "paragraph 1", "", "paragraph 2": line 5.
  check(
    await waitNav(`mdview-newbuf:5:5:`),
    `the new-buffer item sends the selected lines (${JSON.stringify(navSeen.map(r => r.href).filter(h => h.startsWith('mdview-newbuf')))})`,
  );
  await page.click('.mdview-copy-button');
  await page.click('.mdview-copy-menu [data-action="new-tab"]');
  check(
    await waitNav(`mdview-newtab:5:5:`),
    'the new-tab item is its own entry and asks for a tab',
  );

  // Open files that belong together: a color strip on top of each button (browser.buffer_colors, a provider), the
  // group's name in the title and for screen readers, and every color of the palette at least 3:1 against the bar
  // (dark in every theme), measured here in light and in dark.
  const gbuf = (id, name, current, group) => ({
    id,
    name,
    md: true,
    modified: false,
    current,
    ...(group ? { group } : {}),
  });
  const labels = ['Alpha', 'Beta', 'Gamma', 'Delta', 'Epsilon', 'Zeta', 'Eta', 'Theta'];
  const grouped = labels.map((label, i) =>
    gbuf(20 + i, `${label.toLowerCase()}.md`, i === 0, { label, color: i + 1 }),
  );
  grouped.push(
    gbuf(40, 'plain.md', false),
    gbuf(41, 'alpha-2.md', false, { label: 'Alpha', color: 1 }),
  );
  await control({
    tabs: false,
    buffers: grouped,
    groups: [{ id: 9, nr: 1, current: true, buffers: grouped }],
  });
  await page.waitForSelector('#mdview-bufferbar [data-group-color]', { timeout: 5000 });
  const luminance = rgb => {
    const [r, g, b] = rgb.map(v => {
      const c = v / 255;
      return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  };
  const ratio = (a, b) => {
    const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
    return (hi + 0.05) / (lo + 0.05);
  };
  const rgbOf = css =>
    css
      .match(/[\d.]+/g)
      .slice(0, 3)
      .map(Number);
  for (const scheme of ['light', 'dark']) {
    await page.emulateMedia({ colorScheme: scheme });
    const seen = await page.evaluate(() => {
      const bar = document.getElementById('mdview-bufferbar');
      const bg = getComputedStyle(bar).backgroundColor;
      const strips = [...bar.querySelectorAll('.mdview-bufitem > button[data-group-color]')].map(
        b => ({
          color: b.dataset.groupColor,
          stripe: getComputedStyle(b, '::before').borderTopColor,
          width: getComputedStyle(b, '::before').borderTopWidth,
          title: b.title,
          sr: b.querySelector('.mdview-sr-only')?.textContent ?? '',
        }),
      );
      const plain = bar.querySelector('button[data-buf="40"]');
      return { bg, strips, plainStripe: getComputedStyle(plain, '::before').content };
    });
    const bg = rgbOf(seen.bg);
    const low = seen.strips.filter(st => ratio(rgbOf(st.stripe), bg) < 3);
    check(
      seen.strips.length === 9,
      `${scheme}: nine grouped buffers carry a strip (${seen.strips.length})`,
    );
    check(
      low.length === 0,
      `${scheme}: every strip color is at least 3:1 against the bar (lowest ${Math.min(...seen.strips.map(st => ratio(rgbOf(st.stripe), bg))).toFixed(2)})`,
    );
    check(
      new Set(seen.strips.slice(0, 8).map(st => st.stripe)).size === 8,
      `${scheme}: the eight groups have eight different colors`,
    );
    check(
      seen.strips.every(st => st.width === '3px') &&
        seen.strips.every(st => st.title.includes('(group: ')),
      `${scheme}: a strip is 3px and the title names the group`,
    );
    check(
      seen.plainStripe === 'none' || seen.plainStripe === 'normal',
      `${scheme}: a buffer without a group has no strip`,
    );
    await page.screenshot({
      path: resolve(outDir, `buffer_groups_${scheme}.png`),
      clip: { x: 0, y: 0, width: 900, height: 140 },
    });
    console.log(`screenshot: ${resolve(outDir, `buffer_groups_${scheme}.png`)}`);
  }
  await page.emulateMedia({ colorScheme: null });
  check(
    (await page.getAttribute('#mdview-bufferbar button[data-buf="20"]', 'title')).includes(
      '(group: Alpha)',
    ) &&
      (await page.textContent('#mdview-bufferbar button[data-buf="20"] .mdview-sr-only')) ===
        ', group: Alpha',
    'the group is named in the title and for a screen reader',
  );

  await control({ buffers: false, groups: false });
  await page.waitForFunction(
    () =>
      document.getElementById('mdview-bufferbar') === null &&
      document.getElementById('mdview-groupbar') === null,
    null,
    { timeout: 5000 },
  );
  check(true, 'buffers: false and groups: false remove those bars');

  await control({ tabs: false });
  await page.waitForFunction(() => document.getElementById('mdview-tabbar') === null, null, {
    timeout: 5000,
  });
  const rootTop = await page.evaluate(
    () => document.getElementById('mdview-root').getBoundingClientRect().top,
  );
  check(rootTop === 0, 'tabs: false removes the bar and gives the height back');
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
