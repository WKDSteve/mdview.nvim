// Builds the single program: the relay with the client bundle inside, which runs
// as the local app without Neovim (docs/standalone.md). Needs `npm run build`.
//
//   npm run build:app              -> native/server/mdview[.exe]
//   npm run build:app -- --pack    only client.zip (the release builds the rest)

import { execFileSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const cwd = join(root, 'native', 'server');
const go = (...args) => execFileSync('go', args, { cwd, stdio: 'inherit' });

go('run', './cmd/packclient', join(root, 'dist', 'client'), 'client.zip');
if (!process.argv.includes('--pack')) {
  const windows = process.platform === 'win32';
  const output = windows ? 'mdview.exe' : 'mdview';
  // Without a console of its own on Windows: the start menu opens no black window.
  const ldflags = `-s -w${windows ? ' -H=windowsgui' : ''}`;
  go('build', '-tags', 'embedclient', '-trimpath', '-ldflags', ldflags, '-o', output, '.');
  console.log(`[build:app] ${join(cwd, output)}`);
}
