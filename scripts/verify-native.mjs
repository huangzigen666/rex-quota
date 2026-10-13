import { spawn } from 'node:child_process';
import { mkdir, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { runProcess } from './providers.mjs';

const executable = fileURLToPath(new URL('../artifacts/余量.app/Contents/MacOS/RexQuota', import.meta.url));
const child = spawn(executable, ['--demo'], { stdio: ['ignore', 'ignore', 'ignore'] });
const samples = [];
let closed = false;
child.on('close', () => { closed = true; });
process.on('SIGINT', () => child.kill('SIGTERM'));
const start = Date.now();
for (let n = 0; n < 13; n++) {
  await new Promise(r => setTimeout(r, 5000));
  if (closed) break;
  try {
    const line = (await runProcess('/bin/ps', ['-p', String(child.pid), '-o', 'rss=,pcpu=,time='])).trim();
    const [rss, cpu, cpuTime] = line.split(/\s+/);
    samples.push({ elapsedSeconds: (Date.now() - start) / 1000, residentMB: Number(rss) / 1024, lifetimeAverageCPUPercent: Number(cpu), cpuTime });
  } catch { break; }
}
const receipt = { mode: 'native-design-preview', durationSeconds: (Date.now() - start) / 1000,
  processAliveAtEnd: !closed, samples, caveat: '65-second idle observation; not a 10-minute performance acceptance or a background-sync benchmark.' };
await mkdir('evidence', { recursive: true });
await writeFile('evidence/native-performance.json', JSON.stringify(receipt, null, 2) + '\n', { mode: 0o600 });
console.log(JSON.stringify({ pid: child.pid, alive: !closed, sampleCount: samples.length,
  peakResidentMB: Math.max(0, ...samples.map(x => x.residentMB)), durationSeconds: receipt.durationSeconds }));
// Leave the approved preview visible for the user; stop only this verification process.
child.unref();
