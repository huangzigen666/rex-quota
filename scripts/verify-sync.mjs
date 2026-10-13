import { spawn } from 'node:child_process';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { runProcess } from './providers.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const directory = root + 'evidence/sync-v3';
await mkdir(directory, { recursive: true, mode: 0o700 });
const executable = root + 'artifacts/余量-v0.3.app/Contents/MacOS/RexQuota';
const child = spawn(executable, ['--state-directory', directory], { stdio: ['ignore', 'ignore', 'ignore'] });
let closed = false;
child.on('close', () => { closed = true; });
process.on('SIGINT', () => child.kill('SIGTERM'));
const samples = [], observations = new Map();
const start = Date.now();
let stoppedForMemory = false;
for (let n = 0; n < 42; n++) {
  await new Promise(r => setTimeout(r, n < 10 ? 1000 : 5000));
  if (closed) break;
  const lines = await runProcess('/bin/ps', ['-axo', 'pid=,ppid=,rss=,time=']);
  const all = lines.trim().split('\n').map(line => {
    const [pid, parent, rss, cpuTime] = line.trim().split(/\s+/);
    return { pid: Number(pid), parent: Number(parent), residentMB: Number(rss) / 1024, cpuTime };
  });
  const owned = new Set([child.pid]);
  for (let n = 0; n < 10; n++) for (const row of all) if (owned.has(row.parent)) owned.add(row.pid);
  const own = all.find(row => row.pid === child.pid);
  const helpers = all.filter(row => row.pid !== child.pid && owned.has(row.pid));
  if (own) samples.push({ elapsedSeconds: (Date.now() - start) / 1000, residentMB: own.residentMB, cpuTime: own.cpuTime,
    helperCount: helpers.length, helpersResidentMB: helpers.reduce((sum, p) => sum + p.residentMB, 0) });
  if (own?.residentMB > 250) { stoppedForMemory = true; child.kill('SIGTERM'); break; }
  try {
    const snapshot = JSON.parse(await readFile(directory + '/snapshot.json', 'utf8'));
    for (const p of snapshot.providers) if (p.observedAt) {
      if (!observations.has(p.id)) observations.set(p.id, new Set());
      observations.get(p.id).add(p.observedAt);
    }
  } catch { /* absence before first response is expected */ }
}
const counts = Object.fromEntries([...observations].map(([id, values]) => [id, values.size]));
const receipt = { durationSeconds: (Date.now() - start) / 1000, alive: !closed, stoppedForMemory, pid: child.pid, samples, observations: counts,
  scope: 'native app automatic polling; includes sampled child resource costs, not a 10-minute or wake/reset acceptance' };
await writeFile(directory + '/receipt.json', JSON.stringify(receipt, null, 2), { mode: 0o600 });
console.log(JSON.stringify({ ...receipt, samples: undefined, peakResidentMB: Math.max(0, ...samples.map(s => s.residentMB)), peakHelperResidentMB: Math.max(0, ...samples.map(s => s.helpersResidentMB)) }));
// Keep only this newly built app visible for UI verification. Existing previews are untouched.
child.unref();
