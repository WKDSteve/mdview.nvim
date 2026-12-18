// Named *.lint.mjs, not *.test.mjs: it runs under node:test (npm run lint:css), and vitest would otherwise collect it.
// The CSS of the client against its browser target: Biome's useBaseline (`biome.jsonc`) checks every feature; these
// tests hold what the rule cannot see itself. Its target is the repository's (`.mwgrc`), `user-select` is excepted
// only where its `-webkit-` form stands right before it, and the rule does find a feature outside the target in a
// file (a lint that checks nothing would pass as well). Plain Node: it starts Biome.
//
//   npm run lint:css        (biome lint, then this file)

import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const config = readFileSync(join(root, 'biome.jsonc'), 'utf8');

/** The CSS files of the client that biome.jsonc names. */
function styled() {
  const out = [];
  const walk = dir => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const path = join(dir, entry.name);
      if (entry.isDirectory()) walk(path);
      else if (entry.name.endsWith('.css'))
        out.push({ file: path, text: readFileSync(path, 'utf8') });
    }
  };
  walk(join(root, 'src', 'client'));
  return out;
}

test('biome.jsonc checks against the target of .mwgrc', () => {
  const target = JSON.parse(readFileSync(join(root, '.mwgrc'), 'utf8')).baseline;
  assert.equal(target, 'widely');
  assert.deepEqual(
    [...config.matchAll(/"available":\s*"([^"]+)"/g)].map(m => m[1]),
    [target],
  );
});

test('user-select is allowed only where -webkit-user-select stands right before it, with the same value', () => {
  assert.match(config, /"allowProperties":\s*\[[^\]]*"user-select"/);
  const missing = [];
  let seen = 0;
  for (const { file, text } of styled()) {
    const lines = text.split(/\r?\n/);
    lines.forEach((line, i) => {
      const m = line.match(/^\s*user-select:\s*([^;]+);/);
      if (!m) return;
      seen++;
      if (lines[i - 1]?.trim() !== `-webkit-user-select: ${m[1]};`)
        missing.push(`${file}:${i + 1}`);
    });
  }
  assert.ok(seen > 0, 'no user-select found: the walk reads nothing');
  assert.deepEqual(missing, []);
});

test('useBaseline finds what is outside the target, not inside @supports or an exception', t => {
  const dir = mkdtempSync(join(tmpdir(), 'mdview-baseline-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  mkdirSync(join(dir, 'src', 'client'), { recursive: true });
  writeFileSync(join(dir, 'biome.jsonc'), config);
  writeFileSync(
    join(dir, 'src', 'client', 'probe.css'),
    'a { width: abs(20% - 100px); }\n@supports (anchor-name: --a) { b { anchor-name: --a; } }\nc { -webkit-user-select: none; user-select: none; font-family: ui-monospace, monospace; }\n',
  );
  const biome = createRequire(join(root, 'package.json')).resolve('@biomejs/biome/bin/biome');
  const run = spawnSync(
    process.execPath,
    [biome, 'lint', `--config-path=${join(dir, 'biome.jsonc')}`, '--reporter=json', dir],
    { encoding: 'utf8' },
  );
  assert.equal(run.status, 1, `errors found make the step red: ${run.stderr}`);
  const found = JSON.parse(run.stdout)
    .diagnostics.map(d => `${d.location.path.replace(/^.*[\\/]/, '')} ${d.category} ${d.message}`)
    .sort();
  assert.deepEqual(found, [
    "probe.css lint/suspicious/useBaseline CSS function abs isn't part of the chosen Baseline.",
  ]);
});
