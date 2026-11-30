// A stand-in translator for the display-language sheet: language.nvim's `custom` engine runs it with the text on
// stdin. Every non-empty line comes back with the marker `EN~` in front, so the line count stays. With the argument
// `fail` it behaves like an engine without network: a message on stderr and exit 1.
//
//   node TESTS/sheets/fake_translate.mjs [fail]

if (process.argv[2] === 'fail') {
  process.stderr.write('network unreachable (sheet stand-in)\n');
  process.exit(1);
}

let input = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => (input += chunk));
process.stdin.on('end', () => {
  const lines = input.split('\n');
  process.stdout.write(lines.map((line) => (line.trim() === '' ? line : `EN~${line}`)).join('\n'));
});
