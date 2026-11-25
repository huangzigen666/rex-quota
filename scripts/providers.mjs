import { spawn } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const names = { claude: 'Claude', codex: 'ChatGPT', agy: 'Antigravity', grok: 'Grok Bot', deepseek: 'DeepSeek' };
export function unavailable(id, status, note, source = '') {
  return { id, name: names[id], status, note, source, windows: [] };
}
function checkedPercent(value) {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < 0 || value > 100) throw new Error('INVALID_QUOTA');
  return value;
}
function timestamp(value) {
  if (value == null) return null;
  const result = typeof value === 'number' ? value : Date.parse(value) / 1000;
  if (!Number.isFinite(result) || result <= 0) throw new Error('INVALID_RESET');
  return result;
}
function windowLabel(minutes) {
  if (minutes === 300) return '5 小时';
  if (minutes === 10080) return '本周';
  if (minutes != null) return `${minutes} 分钟窗口`;
  return '模型额度';
}

export function parseCodex(result, now = Date.now() / 1000) {
  const buckets = result.rateLimitsByLimitId ?? (result.rateLimits ? { [result.rateLimits.limitId ?? 'codex']: result.rateLimits } : {});
  // The legacy single view names the account's main pool. Model-specific buckets
  // may exist, but they must never replace it as the headline value.
  const legacyKey = result.rateLimits?.limitId;
  const mainKey = legacyKey && buckets[legacyKey] ? legacyKey : buckets.codex ? 'codex' : Object.keys(buckets).sort()[0];
  const keys = Object.keys(buckets).sort((left, right) => {
    if ((left === mainKey) !== (right === mainKey)) return left === mainKey ? -1 : 1;
    return String(buckets[left].limitName ?? left).localeCompare(String(buckets[right].limitName ?? right));
  });
  const windows = [];
  const mainWindows = [];
  for (const bucketId of keys) {
    const bucket = buckets[bucketId];
    const rawName = typeof bucket.limitName === 'string' ? bucket.limitName.trim() : '';
    // limitName is the backend's display label; limitId is an opaque fallback,
    // never guessed into a model name.
    const bucketName = (rawName || (bucketId === 'codex' ? 'Codex' : bucketId)).slice(0, 40);
    for (const part of ['primary', 'secondary']) {
      const w = bucket[part];
      if (!w) continue;
      const minutes = w.windowDurationMins ?? null;
      if (minutes != null && (!Number.isInteger(minutes) || minutes <= 0)) throw new Error('INVALID_WINDOW');
      const id = `${bucketId}:${part}`;
      // Several pools need distinguishable labels; one pool stays compact.
      const rowLabel = keys.length > 1 ? `${bucketName} · ${windowLabel(minutes)}` : windowLabel(minutes);
      const value = { id, label: rowLabel, remainingPercent: 100 - checkedPercent(w.usedPercent), windowMinutes: minutes, resetsAt: timestamp(w.resetsAt) };
      windows.push(value);
      if (bucketId === mainKey) mainWindows.push(value);
    }
  }
  // No bucket names or positional assumptions can create a missing five-hour window.
  if (!windows.length) return unavailable('codex', 'UNSUPPORTED', '服务端未提供额度窗口', 'Codex App Server');
  // Preserve the old headline rule inside the main bucket (5h first), but never let
  // a model-specific bucket replace it.
  const primaryWindowID = (mainWindows.find(w => w.windowMinutes === 300) ?? mainWindows[0] ?? windows[0]).id;
  const plan = result.rateLimits?.planType ?? buckets[mainKey]?.planType;
  return { id: 'codex', name: names.codex, status: 'LIVE', source: 'account/rateLimits/read', observedAt: now,
    note: typeof plan === 'string' ? `Codex 额度 · ${plan.slice(0, 32)}` : 'Codex 额度 · 账户额度', windows, primaryWindowID };
}

export function parseClaude(result, now = Date.now() / 1000, snapshot = false) {
  const rate = result.rate_limits ?? result;
  const windows = [];
  for (const [key, minutes] of [['five_hour', 300], ['seven_day', 10080], ['seven_day_sonnet', 10080], ['seven_day_opus', 10080]]) {
    const w = rate[key];
    if (!w || w.utilization == null && w.used_percentage == null) continue;
    windows.push({ id: key, label: key.endsWith('sonnet') ? 'Sonnet · 本周' : key.endsWith('opus') ? 'Opus · 本周' : windowLabel(minutes),
      remainingPercent: 100 - checkedPercent(w.used_percentage ?? w.utilization), windowMinutes: minutes, resetsAt: timestamp(w.resets_at) });
  }
  if (!windows.length) return unavailable('claude', 'UNSUPPORTED', '当前来源未提供订阅额度', snapshot ? 'Claude Code 状态栏' : 'Claude OAuth usage');
  return { id: 'claude', name: names.claude, status: snapshot ? 'SNAPSHOT' : 'LIVE',
    source: snapshot ? 'Claude Code 状态栏' : 'Claude OAuth usage（兼容接口）', observedAt: now, note: '订阅 · 模型额度', windows };
}

export function parseAgyObservation(groups, observedAt, relay, model = null) {
  if (!Array.isArray(groups) || groups.length > 128) throw new Error('INVALID_USAGE');
  const windows = [], agyIssues = [];
  let count = 0;
  const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value);
  for (const [gi, group] of groups.entries()) {
    if (!isObject(group) || typeof group.name !== 'string' || !group.name.length || group.name.length > 512 || !Array.isArray(group.buckets)) throw new Error('INVALID_USAGE');
    count += group.buckets.length;
    if (count > 512 || group.buckets.some(b => !isObject(b))) throw new Error('INVALID_USAGE');
    for (const [bi, bucket] of group.buckets.entries()) {
      const id = `agy:${gi}:${bi}`;
      try {
        if (typeof bucket.id !== 'string' || !bucket.id.length || bucket.id.length > 512) throw new Error();
        if (bucket.disabled !== undefined && typeof bucket.disabled !== 'boolean') throw new Error();
        const f = bucket.remaining_fraction;
        if (f != null && (typeof f !== 'number' || !Number.isFinite(f) || f < 0 || f > 1)) throw new Error();
        let minutes = null, period;
        if (relay) {
          const m = bucket.window_duration_minutes;
          if (m != null && (!Number.isInteger(m) || m <= 0 || m > 525600)) throw new Error();
          minutes = m ?? null;
          period = m != null ? `${m} 分钟窗口` : '周期未提供';
        } else {
          if (typeof bucket.window !== 'string' || !bucket.window.length || bucket.window.length > 128) throw new Error();
          period = bucket.window;
          minutes = period === '5h' ? 300 : period === 'weekly' ? 10080 : null;
        }
        const reset = bucket.reset_time;
        if (reset != null && typeof reset !== 'number' && typeof reset !== 'string') throw new Error();
        if (typeof reset === 'string' && !/^[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?(?:Z|[+-](?:[01][0-9]|2[0-3]):?[0-5][0-9])$(?![\s\S])/.test(reset)) throw new Error();
        windows.push({ id, bucketID: bucket.id, label: `${group.name} · ${relay ? bucket.id + ' · ' : ''}${minutes === 300 ? '5 小时' : minutes === 10080 ? '本周' : period}`,
          // Epoch 0 is upstream's "no reset scheduled" for an untouched window; keep the row.
          remainingPercent: f == null ? null : f * 100, windowMinutes: minutes, resetsAt: (reset === 0 || (typeof reset === 'string' && Date.parse(reset) === 0)) ? null : timestamp(reset),
          ...(bucket.disabled !== undefined ? { disabled: bucket.disabled } : {}), rawPeriod: period });
      } catch { agyIssues.push(`${id}：记录格式无效，未采用`); }
    }
  }
  const agyModel = typeof model === 'string' && model.trim() ? model.trim() : null;
  return { id: 'agy', name: names.agy, status: relay ? 'SNAPSHOT' : 'LIVE',
    source: relay ? 'Antigravity 状态栏' : 'Antigravity CLI /usage · 只读命令', observedAt,
    note: `${agyModel ? `配置模型：${agyModel} · ` : ''}未确认对应额度 · 权限未确认 · 账户未核验`,
    windows, primaryWindowID: null, agyModel, agyObservation: true, agyIssues };
}

export function parseAgy(result, observedAt = Date.now() / 1000, live = false) {
  if (!result?.quota || typeof result.quota !== 'object' || Array.isArray(result.quota) || Object.keys(result.quota).length > 256) throw new Error('INVALID_USAGE');
  const buckets = Object.keys(result.quota).sort().map(key => {
    const row = result.quota[key];
    return row && typeof row === 'object' && !Array.isArray(row) ? { ...row, id: key } : { id: key, disabled: 'invalid' };
  });
  const value = parseAgyObservation([{ name: '状态栏额度', buckets }], observedAt, true);
  if (live) { value.status = 'LIVE'; value.source = 'Antigravity backend（兼容接口）'; }
  return value;
}

export function parseDeepSeek(result, now = Date.now() / 1000) {
  const balances = result.balance_infos;
  if (!Array.isArray(balances) || !balances.length) throw new Error('INVALID_BALANCE');
  const b = balances.find(v => v.currency === 'CNY') ?? balances[0];
  if (!['CNY', 'USD'].includes(b.currency) || typeof b.total_balance !== 'string' || !/^\d+(\.\d+)?$/.test(b.total_balance)) throw new Error('INVALID_BALANCE');
  return { id: 'deepseek', name: names.deepseek, status: 'LIVE', source: 'GET /user/balance', observedAt: now,
    note: result.is_available === false ? '官方 API · 余额不足' : '官方 API · 可用余额', windows: [], balance: b.total_balance, currency: b.currency };
}

export async function runProcess(command, args, { timeout = 25000, input, cwd = process.cwd(), environment = process.env } = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { cwd, env: environment, stdio: ['pipe', 'pipe', 'pipe'] });
    let output = '', settled = false;
    const finish = (error, value) => {
      if (settled) return;
      settled = true; clearTimeout(timer);
      if (error) { child.kill('SIGTERM'); reject(error); } else resolve(value);
    };
    const timer = setTimeout(() => finish(new Error('TIMEOUT')), timeout);
    child.stdout.on('data', data => {
      output += data.toString();
      if (output.length > 2 * 1024 * 1024) finish(new Error('OUTPUT_LIMIT'));
    });
    // Never log raw stderr: CLI diagnostics may include identities or credentials.
    child.stderr.resume();
    child.on('error', () => finish(new Error('PROCESS_UNAVAILABLE')));
    child.on('close', code => code === 0 ? finish(null, output) : finish(new Error(`PROCESS_EXIT_${code}`)));
    child.stdin.on('error', () => {});
    child.stdin.end(input);
  });
}

export async function readCodex({ command = join(homedir(), '.local/bin/codex'), prefix = [], timeout = 25000 } = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, [...prefix, '-c', 'mcp_servers={}', '-c', 'analytics.enabled=false', 'app-server', '--stdio'], { stdio: ['pipe', 'pipe', 'pipe'] });
    let buffered = '', done = false;
    const finish = (err, result) => {
      if (done) return;
      done = true; clearTimeout(timer);
      child.stdin.end(); child.kill('SIGTERM');
      const killTimer = setTimeout(() => child.kill('SIGKILL'), 1000); killTimer.unref();
      child.once('close', () => clearTimeout(killTimer));
      if (err) reject(err); else resolve(result);
    };
    const timer = setTimeout(() => finish(new Error('TIMEOUT')), timeout);
    const send = msg => child.stdin.write(JSON.stringify(msg) + '\n');
    child.stderr.resume(); child.stdin.on('error', () => {});
    child.once('error', () => finish(new Error('PROCESS_UNAVAILABLE')));
    child.once('close', () => { if (!done) finish(new Error('PROCESS_CLOSED')); });
    child.stdout.on('data', bytes => {
      buffered += bytes.toString();
      if (buffered.length > 2 * 1024 * 1024) return finish(new Error('OUTPUT_LIMIT'));
      let newline;
      while ((newline = buffered.indexOf('\n')) >= 0) {
        const line = buffered.slice(0, newline); buffered = buffered.slice(newline + 1);
        let msg; try { msg = JSON.parse(line); } catch { continue; }
        if (msg.id === 1) {
          if (msg.error) return finish(new Error('INITIALIZE_FAILED'));
          send({ method: 'initialized' });
          send({ id: 2, method: 'account/rateLimits/read' });
        } else if (msg.id === 2) {
          if (msg.error) return finish(new Error(msg.error.code === -32600 ? 'NEEDS_AUTH' : 'RATE_LIMIT_READ_FAILED'));
          try { finish(null, parseCodex(msg.result)); } catch { finish(new Error('INVALID_QUOTA')); }
        }
      }
    });
    send({ id: 1, method: 'initialize', params: { clientInfo: { name: 'rex_quota_probe', title: '余量', version: '0.1.0' }, capabilities: { experimentalApi: false } } });
  });
}

async function requestJSON(url, headers, body) {
  // Secrets travel over stdin, never argv, shell interpolation, receipts or logs.
  const config = [`url = ${JSON.stringify(url)}`, ...Object.entries(headers).map(([name, value]) => `header = ${JSON.stringify(`${name}: ${value}`)}`)];
  if (body) config.push('request = "POST"', `data = ${JSON.stringify(JSON.stringify(body))}`);
  const args = ['--silent', '--show-error', '--fail-with-body', '--connect-timeout', '8', '--max-time', '20', '--config', '-'];
  if (process.env.QUOTA_PROXY) args.push('--proxy', process.env.QUOTA_PROXY);
  const output = await runProcess('/usr/bin/curl', args, { input: config.join('\n') + '\n' });
  try { return JSON.parse(output); } catch { throw new Error('INVALID_RESPONSE'); }
}

export async function readClaude() {
  if (process.env.QUOTA_CLAUDE_STATUSLINE) {
    const data = JSON.parse(await readFile(process.env.QUOTA_CLAUDE_STATUSLINE, 'utf8'));
    // Relay envelope must include collection time; filesystem mtime is not source freshness.
    if (!data.observedAt || !data.payload) throw new Error('INVALID_RELAY');
    return parseClaude(data.payload, data.observedAt, true);
  }
  let credentials;
  try {
    const raw = await runProcess('/usr/bin/security', ['find-generic-password', '-s', 'Claude Code-credentials', '-w'], { timeout: 10000 });
    credentials = JSON.parse(raw).claudeAiOauth;
  } catch {
    return unavailable('claude', 'NEEDS_AUTH', '现有登录凭据不可读取；未改动配置', 'Claude OAuth usage');
  }
  if (!credentials?.accessToken) return unavailable('claude', 'NEEDS_AUTH', '指定来源未取得有效订阅令牌', 'Claude OAuth usage');
  if (credentials.expiresAt && credentials.expiresAt <= Date.now()) return unavailable('claude', 'NEEDS_AUTH', '现有登录已过期，请在 Claude Code 中登录', 'Claude OAuth usage');
  const data = await requestJSON('https://api.anthropic.com/api/oauth/usage', {
    Authorization: `Bearer ${credentials.accessToken}`, 'anthropic-beta': 'oauth-2025-04-20', Accept: 'application/json'
  });
  return parseClaude(data);
}

export async function readAgy() {
  if (process.env.QUOTA_AGY_STATUSLINE) {
    const data = JSON.parse(await readFile(process.env.QUOTA_AGY_STATUSLINE, 'utf8'));
    if (typeof data.observedAt !== 'number' || !Number.isFinite(data.observedAt) || data.observedAt <= 0 || data.observedAt > Date.now() / 1000 + 5 || !data.payload) throw new Error('INVALID_RELAY');
    if (Date.now() / 1000 - data.observedAt > 120) return unavailable('agy', 'ERROR', '状态栏来源已过期；未采用旧额度，未自动切换来源', 'Antigravity 状态栏');
    return parseAgy(data.payload, data.observedAt);
  }
  return unavailable('agy', 'BLOCKED_PERMISSION', '原生额度路径要求信任项目；尚未接入快照', 'Antigravity /usage');
}

export async function readGrok() {
  const observationURL = new URL('../evidence/grok-ui.json', import.meta.url);
  try {
    const observation = JSON.parse(await readFile(fileURLToPath(observationURL), 'utf8'));
    if (observation.origin !== 'native-ui' || !observation.observedAt || observation.quotaKind !== 'trial') throw new Error('INVALID_OBSERVATION');
    return { id: 'grok', name: names.grok, status: 'SNAPSHOT', source: 'Grok Bot 原生设置 · 人工读取快照',
      observedAt: observation.observedAt, note: '试用 · 用量已用完',
      windows: [{ id: 'trial', label: '试用', remainingPercent: 100 - checkedPercent(observation.usedPercent), windowMinutes: null, resetsAt: null }] };
  } catch { /* absence is expected; no automatic UI scraping is claimed */ }
  return unavailable('grok', 'UNSUPPORTED', '周额度可在官方设置查看；自动接入待验证', 'Grok Bot · Usage & Billing');
}

export async function readDeepSeek() {
  const key = process.env.DEEPSEEK_API_KEY;
  if (!key) return unavailable('deepseek', 'BLOCKED_INPUT', '需确认官方 API 登录方式及现有密钥', 'GET /user/balance');
  return parseDeepSeek(await requestJSON('https://api.deepseek.com/user/balance', { Authorization: `Bearer ${key}`, Accept: 'application/json' }));
}

export const adapters = { claude: readClaude, codex: readCodex, agy: readAgy, grok: readGrok, deepseek: readDeepSeek };
