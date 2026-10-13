import { runProcess } from './providers.mjs';
import { mkdir, chmod, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';

// A bounded read-only slash command, not a prompt. Never answer a trust gate.
const cwd = join(process.cwd(), 'evidence/agy-readonly');
await mkdir(cwd, { recursive: true, mode: 0o700 });
for (const name of ['open', 'xdg-open', 'browser-guard']) {
  const path = join(cwd, name);
  await writeFile(path, '#!/bin/sh\nexit 1\n', { mode: 0o700 });
  await chmod(path, 0o700);
}
try {
  const raw = await runProcess(join(homedir(), '.local/bin/agy'), ['--print', '/usage', '--output-format', 'json', '--mode', 'plan', '--sandbox', '--print-timeout', '30s', '--log-file', join(cwd, 'diagnostic.log')], {
    cwd, timeout: 40000,
    environment: { ...process.env, BROWSER: join(cwd, 'browser-guard'), PATH: `${cwd}:${process.env.PATH}` }
  });
  const payload = JSON.parse(raw);
  // Only schema and numeric quota metadata are printed; no identities or text.
  const shape = value => Array.isArray(value) ? value.slice(0, 10).map(shape) : value && typeof value === 'object'
    ? Object.fromEntries(Object.entries(value).map(([k, v]) => [k, shape(v)]))
    : typeof value === 'number' || typeof value === 'boolean' ? value : value == null ? null : 'string';
  console.log(JSON.stringify(shape(payload)));
  await writeFile(join(cwd, 'response.json'), JSON.stringify({ status: payload.status, num_turns: payload.num_turns, command: payload.command }), { mode: 0o600 });
} catch (error) { console.log(JSON.stringify({ status: 'NOT_CONNECTED', code: error.message })); }
