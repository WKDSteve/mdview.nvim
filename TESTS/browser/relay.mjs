// TESTS/browser/relay.mjs -- the one way a browser script starts its relay.
//
// Ready means: this very child has printed "Running on http://localhost:<port>" (it does so once the port is bound).
// Asking /health would not say that: it is answered just as well by a relay of another script on the same port.
// A port that is taken is tried again with another one; every other way of not coming up is an error that names the
// script, the port and what the relay said.
import { spawn } from 'node:child_process';

const TAKEN =
  /address already in use|Only one usage of each socket address|forbidden by its access permissions/i;
const KEPT = 4000; // characters of the relay's output that are told

const randomPort = () => 43500 + Math.floor(Math.random() * 400);

/**
 * @param {{ name: string, exe: string, args: string[], script?: string, nextPort?: () => number, tries?: number, timeoutMs?: number }} o
 * @returns {Promise<{ port: number, base: string, stdout: import('node:stream').Readable, kill: () => void, expectEnd: () => void }>}
 */
export async function startRelay({
  name,
  exe,
  args,
  script,
  nextPort = randomPort,
  tries = 5,
  timeoutMs = 15000,
}) {
  for (let attempt = 1; ; attempt++) {
    const port = nextPort();
    const child = spawn(exe, [...(script ? [script] : []), '--port', String(port), ...args], {
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    let output = '';
    const keep = chunk => {
      output = (output + chunk).slice(-KEPT);
    };
    // Read to the end of the run: a pipe nobody empties stops the relay.
    child.stdout.setEncoding('utf8').on('data', keep);
    child.stderr.setEncoding('utf8').on('data', keep);

    const failed = await new Promise(resolve => {
      const done = why => {
        clearTimeout(timer);
        child.off('close', closed).off('error', broke);
        child.stdout.off('data', announced);
        resolve(why);
      };
      const announced = () => {
        if (output.includes(`Running on http://localhost:${port}`)) done(null);
      };
      const closed = (code, signal) => done(`ended at start (${signal ?? `exit ${code}`})`);
      const broke = error => done(`could not be started: ${error.message}`);
      const timer = setTimeout(() => done(`was not up after ${timeoutMs} ms`), timeoutMs);
      child.on('close', closed).on('error', broke);
      child.stdout.on('data', announced);
    });

    if (failed === null) {
      let ours = false;
      const gone = (code, signal) => {
        if (!ours)
          console.log(
            `  FAIL ${name}: the relay on port ${port} ended (${signal ?? `exit ${code}`}):\n${output}`,
          );
      };
      child.on('exit', gone);
      const kill = () => {
        ours = true;
        child.kill();
      };
      process.once('exit', kill); // a script that throws leaves no relay behind
      // For a script that has the relay end by itself: that is then no failure.
      const expectEnd = () => {
        ours = true;
      };
      return {
        port,
        base: `http://127.0.0.1:${port}`,
        stdout: child.stdout,
        kill,
        expectEnd,
      };
    }

    child.kill();
    if (TAKEN.test(output) && attempt < tries) continue;
    throw new Error(
      `${name}: the relay on port ${port} ${failed} (try ${attempt} of ${tries}); it said:\n${output || '(nothing)'}`,
    );
  }
}
