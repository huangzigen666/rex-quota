// Cross-platform quota readers for the CLI compatibility layer (phase 1).
// Pure Node APIs only: no /bin/sh, no /usr/bin/security, no Apple frameworks.
// The macOS app keeps its own Swift adapters; this module shares the JSON schema
// (id/name/status/source/observedAt/note/windows/balance/currency).

import { spawn } from 'node:child_process';
import { accessSync, constants, existsSync, readFileSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { delimiter, join } from 'node:path';
import { parseClaude, parseCodex, parseDeepSeek, unavailable } from './providers.mjs';

export const PROVIDER_IDS = ['claude', 'codex', 'agy', 'grok', 'deepseek'];

const NAMES = { claude: 'Claude', codex: 'ChatGPT', agy: 'Antigravity', grok: 'Grok Bot', deepseek: 'DeepSeek' };

function windowLabel(minutes) {
  if (minutes === 300) return '5 小时';
  if (minutes === 10080) return '本周';
  if (minutes != null) return `${minutes} 分钟窗口`;
  return '模型额度';
}

function timestamp(value) {
  if (value == null) return null;
  const result = typeof value === 'number' ? value : Date.parse(value) / 1000;
  if (!Number.isFinite(result) || result <= 0) throw new Error('INVALID_RESET');
  return result;
}

/** Resolve a command on PATH without invoking a shell (Windows-aware). */
export function resolveExecutable(name, { env = process.env, platform = process.platform } = {}) {
  const pathValue = env.PATH || env.Path || '';
  const dirs = pathValue.split(delimiter).filter(Boolean);
  const extensions = platform === 'win32'
    ? ['.exe', '.com', '.bat', '.cmd']
    : [''];
  for (const dir of dirs) {
    for (const extension of extensions) {
      const candidate = join(dir, platform === 'win32' ? `${name}${extension}` : name);
      try {
        accessSync(candidate, platform === 'win32' ? constants.F_OK : constants.X_OK);
        return candidate;
      } catch { /* keep looking */ }
    }
  }
  return null;
}

/** Run a process and collect stdout only; stderr is never surfaced or logged. */
export function runProcess(command, args, { env = process.env, timeout = 25000, input = '' } = {}) {
  return new Promise((resolve, reject) => {
    if (command === null || command === undefined) { reject(new Error('PROCESS_UNAVAILABLE')); return; }
    if (process.platform === 'win32' && /\.(bat|cmd)$/i.test(command)) {
      // cmd shims need shell quoting we do not guess; fail closed instead of injecting.
      reject(new Error('UNSUPPORTED_SHIM'));
      return;
    }
    let child;
    try {
      child = spawn(command, args, { env, stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });
    } catch { reject(new Error('PROCESS_UNAVAILABLE')); return; }
    let output = '';
    let settled = false;
    const finish = (error, value) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (error) { try { child.kill(); } catch { /* ignore */ } reject(error); } else { resolve(value); }
    };
    const timer = setTimeout(() => finish(new Error('TIMEOUT')), timeout);
    child.stdout.on('data', (chunk) => {
      output += chunk.toString();
      if (output.length > 2 * 1024 * 1024) finish(new Error('OUTPUT_LIMIT'));
    });
    child.stderr.resume();
    child.on('error', () => finish(new Error('PROCESS_UNAVAILABLE')));
    child.on('close', (code) => code === 0 ? finish(null, output) : finish(new Error(`PROCESS_EXIT_${code}`)));
    child.stdin.on('error', () => {});
    child.stdin.end(input);
  });
}

async function requestJSON(url, headers, { timeout = 20000 } = {}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeout);
  try {
    const response = await fetch(url, {
      headers: { Accept: 'application/json', ...headers },
      redirect: 'error',
      signal: controller.signal,
    });
    if ([401, 403].includes(response.status)) throw new Error('NEEDS_AUTH');
    if (response.status === 429) throw new Error('RATE_LIMIT');
    if (!response.ok) throw new Error('HTTP_STATUS');
    return await response.json();
  } catch (error) {
    if (error?.name === 'AbortError') throw new Error('TIMEOUT');
    throw error instanceof Error ? error : new Error('NETWORK');
  } finally {
    clearTimeout(timer);
  }
}

export function matchAntigravityGroup(name, desc, currentModel) {
  const model = currentModel.toLowerCase();
  const gName = name.toLowerCase();
  const gDesc = (desc || '').toLowerCase();
  if (model.includes('argon')) return gName.includes('argon') || gDesc.includes('argon');
  if (['claude', 'sonnet', 'opus', 'haiku', 'gpt', 'openai', '3p'].some(k => model.includes(k))) {
    return ['claude', 'gpt', 'opus', 'sonnet'].some(k => gName.includes(k) || gDesc.includes(k));
  }
  if (['gemini', 'flash', 'pro'].some(k => model.includes(k)) && !model.includes('argon')) {
    return (gName.includes('gemini') || gDesc.includes('gemini') || gDesc.includes('flash') || gDesc.includes('pro')) && !gName.includes('argon');
  }
  return false;
}

/** Parse the Antigravity CLI `/usage` JSON (CLI 1.4.1+, generic groups/buckets). */
export function parseAgyUsage(result, now = Date.now() / 1000, currentModel = null) {
  if (result?.status !== 'SUCCESS' || result?.num_turns !== 0) throw new Error('INVALID_USAGE');
  const command = result.command;
  if (command?.name !== 'usage' || !Array.isArray(command?.data?.groups)) throw new Error('INVALID_USAGE');
  const matchingWindows = [];
  const otherWindows = [];
  const seen = new Set();
  let targetPrimaryID = null;

  for (const group of command.data.groups) {
    if (typeof group?.name !== 'string' || !Array.isArray(group?.buckets)) throw new Error('INVALID_USAGE');
    const isCurrent = currentModel ? matchAntigravityGroup(group.name, group.description, currentModel) : false;
    let groupPreferredPrimary = null;
    const groupWindows = [];

    for (const bucket of group.buckets) {
      if (bucket?.disabled === true) continue;
      if (typeof bucket?.id !== 'string' || typeof bucket?.window !== 'string') throw new Error('INVALID_USAGE');
      const fraction = bucket.remaining_fraction;
      if (typeof fraction !== 'number' || !Number.isFinite(fraction) || fraction < 0 || fraction > 1 || seen.has(bucket.id)) throw new Error('INVALID_USAGE');
      seen.add(bucket.id);
      const minutes = bucket.window === '5h' ? 300 : bucket.window === 'weekly' ? 10080 : null;
      groupWindows.push({
        id: bucket.id,
        label: `${group.name.slice(0, 40)} · ${windowLabel(minutes)}`,
        remainingPercent: fraction * 100,
        windowMinutes: minutes,
        resetsAt: timestamp(bucket.reset_time),
      });
      if (!groupPreferredPrimary || bucket.window === '5h') groupPreferredPrimary = bucket.id;
    }

    if (isCurrent) {
      matchingWindows.push(...groupWindows);
      if (!targetPrimaryID) targetPrimaryID = groupPreferredPrimary;
    } else {
      otherWindows.push(...groupWindows);
    }
  }

  const windows = [...matchingWindows, ...otherWindows];
  if (!windows.length) throw new Error('INVALID_USAGE');
  const primaryWindowID = targetPrimaryID || windows.find(w => w.windowMinutes === 300)?.id || windows[0]?.id;
  const note = currentModel ? `当前模型：${currentModel} · 组内共享，组间独立` : '模型分组额度 · 组内共享，组间独立';
  return {
    id: 'agy', name: NAMES.agy, status: 'LIVE', source: 'Antigravity CLI /usage · 只读命令',
    observedAt: now, note, windows, primaryWindowID,
  };
}

function errorNote(error) {
  const code = error instanceof Error ? error.message : '';
  if (code === 'NEEDS_AUTH') return '现有登录凭据不可用，请在原客户端检查登录';
  if (code === 'TIMEOUT') return '本次读取超时';
  if (code === 'RATE_LIMIT') return '服务端要求稍后重试';
  if (code === 'UNSUPPORTED_SHIM') return '暂不支持 .cmd/.bat 形式的 CLI，请使用 .exe';
  if (code.startsWith('PROCESS_EXIT')) return '本机 CLI 返回非零状态，未采用本次数据';
  return '本次读取失败，未采用本次数据';
}

export function createReaders({ env = process.env, platform = process.platform } = {}) {
  const resolve = (name) => resolveExecutable(name, { env, platform });

  async function codex() {
    const command = resolve('codex');
    if (!command) return unavailable('codex', 'UNSUPPORTED', '未找到本机 codex CLI', 'Codex App Server');
    try {
      const { readCodex } = await import('./providers.mjs');
      return await readCodex({ command, timeout: 25000 });
    } catch (error) {
      return unavailable('codex', 'ERROR', errorNote(error), 'Codex App Server');
    }
  }

  function detectAgyModel() {
    if (env.ANTIGRAVITY_MODEL || env.AGY_MODEL || env.GEMINI_MODEL) {
      return env.ANTIGRAVITY_MODEL || env.AGY_MODEL || env.GEMINI_MODEL;
    }
    try {
      const p = join(homedir(), '.gemini/antigravity-cli/settings.json');
      if (existsSync(p)) {
        const json = JSON.parse(readFileSync(p, 'utf8'));
        if (json.model) return json.model;
      }
    } catch {}
    return null;
  }

  async function agy() {
    const command = resolve('agy');
    if (!command) return unavailable('agy', 'UNSUPPORTED', '未找到本机 agy CLI', 'Antigravity CLI /usage');
    try {
      const output = await runProcess(command, ['--print', '/usage', '--output-format', 'json', '--mode', 'plan', '--sandbox', '--print-timeout', '30s'], { env, timeout: 40000 });
      return parseAgyUsage(JSON.parse(output), Date.now() / 1000, detectAgyModel());
    } catch (error) {
      return unavailable('agy', 'ERROR', errorNote(error), 'Antigravity CLI /usage');
    }
  }

  async function deepseek() {
    const key = env.DEEPSEEK_API_KEY || env.REXQUOTA_DEEPSEEK_API_KEY;
    if (!key) return unavailable('deepseek', 'BLOCKED_INPUT', '未设置 DEEPSEEK_API_KEY', 'GET /user/balance');
    try {
      const data = await requestJSON('https://api.deepseek.com/user/balance', { Authorization: `Bearer ${key}` });
      return parseDeepSeek(data);
    } catch (error) {
      return unavailable('deepseek', error?.message === 'NEEDS_AUTH' ? 'NEEDS_AUTH' : 'ERROR', errorNote(error), 'GET /user/balance');
    }
  }

  async function claude() {
    let credentials = null;
    let source = 'Claude OAuth usage（兼容接口）';
    if (env.CLAUDE_CODE_CREDENTIALS_JSON) {
      try { credentials = JSON.parse(env.CLAUDE_CODE_CREDENTIALS_JSON); } catch { credentials = null; }
    } else if (env.CLAUDE_CODE_CREDENTIALS_FILE) {
      try { credentials = JSON.parse(await readFile(env.CLAUDE_CODE_CREDENTIALS_FILE, 'utf8')); } catch { credentials = null; }
    } else {
      try { credentials = JSON.parse(readFileSync(join(homedir(), '.claude', '.credentials.json'), 'utf8')); } catch { credentials = null; }
    }
    const oauth = credentials?.claudeAiOauth ?? credentials;
    if (!oauth?.accessToken) return unavailable('claude', 'NEEDS_AUTH', '未取得 Claude Code 凭据；可设置 CLAUDE_CODE_CREDENTIALS_FILE', source);
    if (oauth.expiresAt && oauth.expiresAt <= Date.now()) return unavailable('claude', 'NEEDS_AUTH', '现有登录已过期，请在 Claude Code 中重新登录', source);
    try {
      const data = await requestJSON('https://api.anthropic.com/api/oauth/usage', {
        Authorization: `Bearer ${oauth.accessToken}`, 'anthropic-beta': 'oauth-2025-04-20',
      });
      return parseClaude(data);
    } catch (error) {
      return unavailable('claude', error?.message === 'NEEDS_AUTH' ? 'NEEDS_AUTH' : 'ERROR', errorNote(error), source);
    }
  }

  async function grok() {
    return unavailable('grok', 'UNSUPPORTED', 'Grok Bot 自动额度来源尚未验证；不会读取聊天或浏览器凭据', 'Grok Bot · Usage & Billing');
  }

  return { claude, codex, agy, grok, deepseek };
}

export async function readAll({ env = process.env, platform = process.platform, readers } = {}) {
  const active = readers ?? createReaders({ env, platform });
  const values = await Promise.all(PROVIDER_IDS.map(async (id) => {
    try {
      return await active[id]();
    } catch (error) {
      return unavailable(id, 'ERROR', errorNote(error), '');
    }
  }));
  return { generatedAt: Date.now() / 1000, providers: values };
}

export function doctor({ env = process.env, platform = process.platform } = {}) {
  const resolve = (name) => resolveExecutable(name, { env, platform });
  const credentials = {
    deepseek: Boolean(env.DEEPSEEK_API_KEY || env.REXQUOTA_DEEPSEEK_API_KEY),
    claude: Boolean(env.CLAUDE_CODE_CREDENTIALS_JSON || env.CLAUDE_CODE_CREDENTIALS_FILE || fileExists(join(homedir(), '.claude', '.credentials.json'))),
  };
  const providers = PROVIDER_IDS.map((id) => {
    const executable = ['codex', 'agy'].includes(id) ? resolve(id) : null;
    const credential = id === 'deepseek' || id === 'claude' ? credentials[id] : null;
    const ready = id === 'grok' ? false : (executable !== null || credential === true);
    return { id, name: NAMES[id], executable, credential, ready };
  });
  return {
    generatedAt: Date.now() / 1000,
    platform,
    arch: process.arch,
    runtime: process.versions.bun ? `bun ${process.versions.bun}` : `node ${process.versions.node}`,
    providers,
  };
}

function fileExists(path) {
  try { accessSync(path, constants.F_OK); return true; } catch { return false; }
}
