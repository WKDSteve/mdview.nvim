// TESTS/browser/fake-relay.mjs -- stands in for the relay in relay.check.mjs: binds --port as the relay does and
// announces it, or says why not and ends. `--silent` never announces, `--stop` ends without binding.
import { createServer } from 'node:http';

const port = Number(process.argv[process.argv.indexOf('--port') + 1]);
if (process.argv.includes('--stop')) {
  console.error('server error: no web root');
  process.exit(1);
}
const server = createServer((_, res) => res.end('ok'));
server.on('error', error => {
  console.error(`server error: ${error.message}`);
  process.exit(1);
});
server.listen(port, '127.0.0.1', () => {
  if (!process.argv.includes('--silent')) console.log(`Running on http://localhost:${port}`);
});
