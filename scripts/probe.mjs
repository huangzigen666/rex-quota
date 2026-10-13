import { mkdir, rename, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { adapters, unavailable } from './providers.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const outputAt = args.indexOf('--output');
const output = resolve(outputAt >= 0 ? args[outputAt + 1] : resolve(root, 'evidence/snapshot.json'));
if (!output.startsWith(root + '/')) throw new Error('OUTPUT_OUTSIDE_PROJECT');
const selectedAt = args.indexOf('--providers');
const selected = selectedAt >= 0 ? args[selectedAt + 1].split(',') : Object.keys(adapters);
if (selected.some(id => !adapters[id])) throw new Error('UNKNOWN_PROVIDER');
const startedAt = Date.now() / 1000;
const results = await Promise.all(Object.keys(adapters).map(async id => {
  if (!selected.includes(id)) return unavailable(id, 'NOT_CONNECTED', '本次未执行探测');
  try { return await adapters[id](); }
  catch (error) {
    const code = ['TIMEOUT', 'PROCESS_UNAVAILABLE', 'NEEDS_AUTH', 'INVALID_QUOTA', 'INVALID_RESET', 'INVALID_BALANCE', 'INVALID_RELAY'].includes(error.message) ? error.message : 'REQUEST_FAILED';
    return unavailable(id, code === 'NEEDS_AUTH' ? 'NEEDS_AUTH' : 'ERROR', `额度读取未完成 · ${code}`);
  }
}));
const snapshot = { generatedAt: startedAt, providers: results };
await mkdir(dirname(output), { recursive: true });
const temp = `${output}.tmp-${process.pid}`;
await writeFile(temp, JSON.stringify(snapshot, null, 2) + '\n', { mode: 0o600 });
await rename(temp, output);
for (const p of results) console.log(`${p.name}: ${p.status} (${p.windows.length} quota windows)`);
