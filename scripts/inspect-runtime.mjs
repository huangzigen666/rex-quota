import { readFile } from 'node:fs/promises';
import { runProcess } from './providers.mjs';
import { homedir } from 'node:os';
import { join } from 'node:path';

// Diagnostic reports key names/types only; token values and identities never leave memory.
function shape(object, depth = 0) {
  if (depth > 2 || !object || typeof object !== 'object') return typeof object;
  return Object.fromEntries(Object.entries(object).map(([key, value]) => [key,
    typeof value === 'object' && !Array.isArray(value) ? shape(value, depth + 1) : typeof value]));
}
try {
  const raw = await runProcess('/usr/bin/security', ['find-generic-password', '-s', 'Claude Code-credentials', '-w'], { timeout: 10000 });
  console.log('Claude credential schema:', JSON.stringify(shape(JSON.parse(raw))));
} catch { console.log('Claude credential schema: unavailable'); }
try {
  const raw = await readFile(join(homedir(), '.gemini/antigravity-cli/antigravity-oauth-token'), 'utf8');
  console.log('agy credential schema:', JSON.stringify(shape(JSON.parse(raw))));
} catch { console.log('agy credential schema: unavailable'); }
