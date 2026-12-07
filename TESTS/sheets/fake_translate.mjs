// A stand-in translator for the display-language sheets: language.nvim's `custom` engine runs it with the text on
// stdin. Every non-empty line comes back with the marker `EN~` in front, so the line count stays. The first argument
// picks how it behaves:
//   ok     (default) translate as above
//   fail   an engine without network: a message on stderr and exit 1, before reading anything
//   abort  an engine that breaks off mid-run: half of the translation on stdout, a message on stderr, exit 1
//   slow   write its pid to the file named by the second argument, then answer only after 20 s (a run in flight
//          that the editor cancels)
//
//   node TESTS/sheets/fake_translate.mjs [ok|fail|abort|slow <pidfile>]

import { writeFileSync } from 'node:fs';

const mode = process.argv[2] || 'ok';

if (mode === 'fail') {
  process.stderr.write('network unreachable (sheet stand-in)\n');
  process.exit(1);
}

const translate = lines => lines.map(line => (line.trim() === '' ? line : `EN~${line}`));

let input = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', chunk => (input += chunk));
process.stdin.on('end', () => {
  const lines = input.split('\n');
  if (mode === 'abort') {
    process.stdout.write(translate(lines.slice(0, Math.ceil(lines.length / 2))).join('\n'));
    process.stderr.write('connection reset by peer (sheet stand-in)\n');
    process.exit(1);
  }
  if (mode === 'slow') {
    writeFileSync(process.argv[3], String(process.pid));
    setTimeout(() => process.stdout.write(translate(lines).join('\n')), 20000);
    return;
  }
  process.stdout.write(translate(lines).join('\n'));
});
