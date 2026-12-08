// Pure-Node, cross-platform read-only local CLI usage scanner & burn-rate engine.
// Zero third-party dependencies. Never modifies external CLI configs or logs.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import zlib from 'node:zlib';

function defaultWeightedUnits(freshInput, cacheRead, cacheWrite, billableOutput) {
  return freshInput * 1.0 + cacheWrite * 1.25 + cacheRead * 0.10 + billableOutput * 5.0;
}

function parseTs(value) {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return value > 1e12 ? value / 1000 : value;
  }
  if (typeof value === 'string' && value.length > 0) {
    const ms = Date.parse(value);
    if (Number.isFinite(ms)) return ms / 1000;
  }
  return 0;
}

function toInt(value) {
  return typeof value === 'number' && Number.isFinite(value) ? Math.max(0, Math.trunc(value)) : 0;
}

function resolveHome(env) {
  return env.HOME || env.USERPROFILE || os.homedir();
}

function shortenPath(fullPath, homeDir) {
  if (homeDir && (fullPath === homeDir || fullPath.startsWith(homeDir + path.sep))) {
    return '~' + fullPath.slice(homeDir.length);
  }
  return fullPath;
}

function recentFiles(rootDir, cutoffMs, predicate) {
  if (!fs.existsSync(rootDir)) return [];
  const results = [];
  const stack = [rootDir];
  while (stack.length > 0) {
    const dir = stack.pop();
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { continue; }
    for (const entry of entries) {
      if (entry.name.startsWith('.')) continue;
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        stack.push(full);
      } else if (entry.isFile() && predicate(full, entry.name)) {
        try {
          const stat = fs.statSync(full);
          if (stat.mtimeMs >= cutoffMs) results.push({ path: full, mtimeMs: stat.mtimeMs });
        } catch {}
      }
    }
  }
  return results;
}

function readLines(filePath) {
  try {
    return fs.readFileSync(filePath, 'utf8').split(/\r?\n/).filter((l) => l.trim().length > 0);
  } catch {
    return [];
  }
}

function upsertEvent(map, event) {
  const existing = map.get(event.dedupKey);
  if (!existing) {
    map.set(event.dedupKey, event);
    return;
  }
  existing.freshInput = Math.max(existing.freshInput, event.freshInput);
  existing.cacheRead = Math.max(existing.cacheRead, event.cacheRead);
  existing.cacheWrite = Math.max(existing.cacheWrite, event.cacheWrite);
  existing.billableOutput = Math.max(existing.billableOutput, event.billableOutput);
  existing.ts = Math.max(existing.ts, event.ts);
  if (event.costUSDMicros != null) {
    existing.costUSDMicros = existing.costUSDMicros == null
      ? event.costUSDMicros
      : Math.max(existing.costUSDMicros, event.costUSDMicros);
  }
  existing.weightedUnits = defaultWeightedUnits(
    existing.freshInput, existing.cacheRead, existing.cacheWrite, existing.billableOutput,
  );
}

function makeEvent({
  dedupKey, ts, cli, project = 'unknown', sessionID, isSubagent = false,
  model = cli, freshInput = 0, cacheRead = 0, cacheWrite = 0, billableOutput = 0, costUSDMicros = null,
}) {
  const fi = Math.max(0, freshInput);
  const cr = Math.max(0, cacheRead);
  const cw = Math.max(0, cacheWrite);
  const bo = Math.max(0, billableOutput);
  return {
    dedupKey,
    ts,
    cli,
    project: project || 'unknown',
    sessionID,
    isSubagent,
    model: model || cli,
    freshInput: fi,
    cacheRead: cr,
    cacheWrite: cw,
    billableOutput: bo,
    costUSDMicros,
    weightedUnits: defaultWeightedUnits(fi, cr, cw, bo),
  };
}

// 1. Claude Code
function scanClaude(eventMap, homeDir, env, cutoffMs) {
  const root = env.CLAUDE_CONFIG_DIR
    ? path.join(env.CLAUDE_CONFIG_DIR, 'projects')
    : path.join(homeDir, '.claude', 'projects');
  const exists = fs.existsSync(root);
  const files = recentFiles(root, cutoffMs, (_, name) => name.endsWith('.jsonl'));
  for (const { path: file } of files) {
    const folder = path.basename(path.dirname(file));
    const project = folder.split('-').filter(Boolean).pop() || folder;
    const sessionID = path.basename(file, '.jsonl');
    for (const line of readLines(file)) {
      let obj;
      try { obj = JSON.parse(line); } catch { continue; }
      if (obj?.type !== 'assistant') continue;
      const msg = obj.message;
      const usage = msg?.usage;
      if (!msg?.id || !usage) continue;
      upsertEvent(eventMap, makeEvent({
        dedupKey: `claude:${msg.id}`,
        ts: parseTs(obj.timestamp),
        cli: 'claude',
        project,
        sessionID,
        model: msg.model || 'claude',
        freshInput: toInt(usage.input_tokens),
        cacheRead: toInt(usage.cache_read_input_tokens),
        cacheWrite: toInt(usage.cache_creation_input_tokens),
        billableOutput: toInt(usage.output_tokens),
      }));
    }
  }
  return { cli: 'claude', displayName: 'Claude Code', rootPath: shortenPath(root, homeDir), exists, recentFileCount: files.length };
}

// 2. Codex CLI
function scanCodex(eventMap, homeDir, env, cutoffMs) {
  const root = env.CODEX_HOME
    ? path.join(env.CODEX_HOME, 'sessions')
    : path.join(homeDir, '.codex', 'sessions');
  const exists = fs.existsSync(root);
  const files = recentFiles(root, cutoffMs, (_, name) => name.startsWith('rollout-') && name.endsWith('.jsonl'));
  for (const { path: file } of files) {
    const sessionID = path.basename(file, '.jsonl');
    let isFork = false;
    let passedBoundary = true;
    let prev = null;
    const lines = readLines(file);
    for (let i = 0; i < lines.length; i += 1) {
      let obj;
      try { obj = JSON.parse(lines[i]); } catch { continue; }
      const topType = obj?.type;
      const payload = obj?.payload;
      const payloadType = payload?.type;
      if (topType === 'session_meta') {
        if (payload?.forked_from_id || payload?.thread_source === 'subagent') {
          isFork = true;
          passedBoundary = false;
        }
        continue;
      }
      if (isFork && !passedBoundary) {
        if (topType === 'task_started' || payloadType === 'task_started') passedBoundary = true;
        if (topType === 'event_msg' && payloadType === 'token_count' && payload?.info?.total_token_usage) {
          const u = payload.info.total_token_usage;
          prev = {
            inp: toInt(u.input_tokens),
            cached: toInt(u.cached_input_tokens),
            cwrite: toInt(u.cache_write_input_tokens),
            outp: toInt(u.output_tokens),
          };
        }
        continue;
      }
      if (topType !== 'event_msg' || payloadType !== 'token_count') continue;
      const u = payload?.info?.total_token_usage;
      if (!u) continue;
      const curr = {
        inp: toInt(u.input_tokens),
        cached: toInt(u.cached_input_tokens),
        cwrite: toInt(u.cache_write_input_tokens),
        outp: toInt(u.output_tokens),
      };
      const delta = prev
        ? {
          inp: Math.max(0, curr.inp - prev.inp),
          cached: Math.max(0, curr.cached - prev.cached),
          cwrite: Math.max(0, curr.cwrite - prev.cwrite),
          outp: Math.max(0, curr.outp - prev.outp),
        }
        : curr;
      prev = curr;
      if (delta.inp + delta.cached + delta.cwrite + delta.outp === 0) continue;
      upsertEvent(eventMap, makeEvent({
        dedupKey: `codex:${sessionID}:${i + 1}`,
        ts: parseTs(obj.timestamp),
        cli: 'codex',
        project: 'codex',
        sessionID,
        isSubagent: isFork,
        model: payload?.model || 'codex',
        freshInput: Math.max(0, delta.inp - delta.cached - delta.cwrite),
        cacheRead: delta.cached,
        cacheWrite: delta.cwrite,
        billableOutput: delta.outp,
      }));
    }
  }
  return { cli: 'codex', displayName: 'Codex CLI', rootPath: shortenPath(root, homeDir), exists, recentFileCount: files.length };
}

// 3. Gemini CLI
function scanGemini(eventMap, homeDir, env, cutoffMs) {
  const roots = env.GEMINI_DATA_DIR
    ? env.GEMINI_DATA_DIR.split(',').map((s) => s.trim()).filter(Boolean)
    : [path.join(homeDir, '.gemini', 'tmp')];
  const exists = roots.some((r) => fs.existsSync(r));
  let totalRecent = 0;
  for (const root of roots) {
    const files = recentFiles(root, cutoffMs, (full, name) => (
      (name.endsWith('.json') || name.endsWith('.jsonl'))
      && (full.includes(`${path.sep}chats${path.sep}`) || full.includes('/chats/'))
    ));
    totalRecent += files.length;
    for (const { path: file } of files) {
      const sessionID = path.basename(file, path.extname(file));
      let raw;
      try { raw = fs.readFileSync(file, 'utf8'); } catch { continue; }
      let messages = [];
      try {
        const doc = JSON.parse(raw);
        if (Array.isArray(doc?.messages)) messages = doc.messages;
      } catch {
        for (const line of raw.split(/\r?\n/)) {
          if (!line.trim()) continue;
          let obj;
          try { obj = JSON.parse(line); } catch { continue; }
          if (obj?.$set) {
            if (obj.$set.message) messages.push(obj.$set.message);
            else if (Array.isArray(obj.$set.messages)) messages = obj.$set.messages;
          } else {
            messages.push(obj);
          }
        }
      }
      for (let i = 0; i < messages.length; i += 1) {
        const msg = messages[i];
        const role = msg?.type || msg?.role || '';
        if (!['gemini', 'model', 'assistant'].includes(role) || !msg?.tokens) continue;
        const t = msg.tokens;
        const rawInput = toInt(t.input);
        const cached = toInt(t.cached);
        const outp = toInt(t.output);
        const thoughts = toInt(t.thoughts);
        if (rawInput + outp + thoughts === 0) continue;
        const mid = msg.id || String(i);
        upsertEvent(eventMap, makeEvent({
          dedupKey: `gemini:${sessionID}:${mid}`,
          ts: parseTs(msg.timestamp),
          cli: 'gemini',
          project: 'gemini',
          sessionID,
          model: msg.model || 'gemini',
          freshInput: Math.max(0, rawInput - cached),
          cacheRead: cached,
          cacheWrite: 0,
          billableOutput: outp + thoughts,
        }));
      }
    }
  }
  return { cli: 'gemini', displayName: 'Gemini CLI', rootPath: shortenPath(roots[0], homeDir), exists, recentFileCount: totalRecent };
}

// 4. OpenCode (read-only SQLite via Node 24 built-in node:sqlite when available)
async function scanOpenCode(eventMap, homeDir, env, cutoffMs) {
  const dbPath = env.OPENCODE_DATA
    ? path.join(env.OPENCODE_DATA, 'opencode.db')
    : process.platform === 'win32' && env.LOCALAPPDATA
      ? path.join(env.LOCALAPPDATA, 'opencode', 'opencode.db')
      : path.join(env.XDG_DATA_HOME || path.join(homeDir, '.local', 'share'), 'opencode', 'opencode.db');
  const exists = fs.existsSync(dbPath);
  if (exists) {
    try {
      const { DatabaseSync } = await import('node:sqlite');
      const db = new DatabaseSync(dbPath, { readOnly: true });
      try {
        const stmt = db.prepare(`
          SELECT
            m.id,
            m.session_id,
            COALESCE(s.directory, 'unknown') AS directory,
            CASE WHEN s.parent_id IS NOT NULL THEN 1 ELSE 0 END AS is_sub,
            COALESCE(json_extract(m.data, '$.modelID'), 'opencode') AS model,
            COALESCE(json_extract(m.data, '$.time.created'), 0) AS created_ms,
            COALESCE(json_extract(m.data, '$.tokens.input'), 0) AS inp,
            COALESCE(json_extract(m.data, '$.tokens.output'), 0) AS outp,
            COALESCE(json_extract(m.data, '$.tokens.reasoning'), 0) AS reasoning,
            COALESCE(json_extract(m.data, '$.tokens.cache.read'), 0) AS c_read,
            COALESCE(json_extract(m.data, '$.tokens.cache.write'), 0) AS c_write,
            json_extract(m.data, '$.cost') AS cost
          FROM message m
          LEFT JOIN session s ON s.id = m.session_id
          WHERE json_valid(m.data)
            AND json_extract(m.data, '$.role') = 'assistant'
            AND COALESCE(json_extract(m.data, '$.time.created'), 0) >= ?
            AND COALESCE(json_extract(m.data, '$.tokens.input'), 0) > 0
        `);
        for (const row of stmt.all(cutoffMs)) {
          const project = row.directory && row.directory !== 'unknown' ? path.basename(row.directory) : 'unknown';
          const costMicros = typeof row.cost === 'number' && Number.isFinite(row.cost)
            ? Math.round(row.cost * 1e6)
            : null;
          upsertEvent(eventMap, makeEvent({
            dedupKey: `opencode:${row.id}`,
            ts: parseTs(row.created_ms),
            cli: 'opencode',
            project,
            sessionID: String(row.session_id),
            isSubagent: Boolean(row.is_sub),
            model: String(row.model || 'opencode'),
            freshInput: toInt(row.inp),
            cacheRead: toInt(row.c_read),
            cacheWrite: toInt(row.c_write),
            billableOutput: toInt(row.outp) + toInt(row.reasoning),
            costUSDMicros: costMicros,
          }));
        }
      } finally {
        db.close();
      }
    } catch {
      // Gracefully skip if node:sqlite is unavailable or DB is locked.
    }
  }
  return { cli: 'opencode', displayName: 'OpenCode', rootPath: shortenPath(dbPath, homeDir), exists, recentFileCount: exists ? 1 : 0 };
}

// 5. Grok Build CLI
function scanGrokBuild(eventMap, homeDir, env, cutoffMs) {
  const root = env.GROK_HOME
    ? path.join(env.GROK_HOME, 'sessions')
    : path.join(homeDir, '.grok', 'sessions');
  const exists = fs.existsSync(root);
  const files = recentFiles(root, cutoffMs, (_, name) => name === 'updates.jsonl');
  for (const { path: file } of files) {
    const sessionID = path.basename(path.dirname(file));
    const cwdEncoded = path.basename(path.dirname(path.dirname(file)));
    let project = cwdEncoded;
    try { project = path.basename(decodeURIComponent(cwdEncoded)) || cwdEncoded; } catch {}
    for (const line of readLines(file)) {
      let obj;
      try { obj = JSON.parse(line); } catch { continue; }
      if (obj?.method !== '_x.ai/session/update') continue;
      const upd = obj?.params?.update;
      if (upd?.sessionUpdate !== 'turn_completed' || !upd?.usage) continue;
      const promptID = upd.prompt_id || 'turn';
      const ts = parseTs(obj.timestamp);
      const modelUsage = upd.usage.modelUsage && Object.keys(upd.usage.modelUsage).length > 0
        ? upd.usage.modelUsage
        : { grok: upd.usage };
      for (const [modelName, u] of Object.entries(modelUsage)) {
        const rawInput = toInt(u.inputTokens);
        const cRead = toInt(u.cachedReadTokens);
        const cWrite = toInt(u.cacheCreationTokens);
        const outp = toInt(u.outputTokens); // reasoningTokens already included
        const costMicros = typeof u.costUsdTicks === 'number' && Number.isFinite(u.costUsdTicks)
          ? Math.trunc(u.costUsdTicks / 10_000)
          : null;
        upsertEvent(eventMap, makeEvent({
          dedupKey: `grok_cli:${sessionID}:${promptID}:${modelName}`,
          ts,
          cli: 'grok_cli',
          project,
          sessionID,
          model: modelName,
          freshInput: Math.max(0, rawInput - cRead - cWrite),
          cacheRead: cRead,
          cacheWrite: cWrite,
          billableOutput: outp,
          costUSDMicros: costMicros,
        }));
      }
    }
  }
  return { cli: 'grok_cli', displayName: 'Grok Build CLI', rootPath: shortenPath(root, homeDir), exists, recentFileCount: files.length };
}

// 6. DeepSeek Harness (`dsh`)
const DSH_RE = /^session(?:\.v(\d+))?\.jsonl(?:\.zstd)?$/;

function readDSHLines(filePath) {
  if (!filePath.endsWith('.zstd')) return readLines(filePath);
  if (typeof zlib.zstdDecompressSync !== 'function') return [];
  try {
    const buf = zlib.zstdDecompressSync(fs.readFileSync(filePath));
    return buf.toString('utf8').split(/\r?\n/).filter((l) => l.trim().length > 0);
  } catch {
    return [];
  }
}

function scanDeepSeekHarness(eventMap, homeDir, env, cutoffMs) {
  const roots = env.DSH_HOME
    ? env.DSH_HOME.split(',').map((s) => path.join(s.trim(), 'sessions')).filter(Boolean)
    : [path.join(homeDir, '.dsh', 'sessions')];
  const exists = roots.some((r) => fs.existsSync(r));
  let sessionCount = 0;
  for (const root of roots) {
    const files = recentFiles(root, cutoffMs, (_, name) => DSH_RE.test(name));
    const byDir = new Map();
    for (const item of files) {
      const dir = path.dirname(item.path);
      const match = DSH_RE.exec(path.basename(item.path));
      const ver = match?.[1] ? Number(match[1]) : 0;
      const cur = byDir.get(dir);
      if (!cur || ver > cur.ver || (ver === cur.ver && item.mtimeMs > cur.mtimeMs)) {
        byDir.set(dir, { path: item.path, ver, mtimeMs: item.mtimeMs });
      }
    }
    sessionCount += byDir.size;
    for (const [dir, chosen] of byDir.entries()) {
      const sessionID = path.basename(dir);
      const project = path.basename(path.dirname(dir)) || 'unknown';
      const lines = readDSHLines(chosen.path);
      for (let i = 0; i < lines.length; i += 1) {
        let obj;
        try { obj = JSON.parse(lines[i]); } catch { continue; }
        const usage = obj?.data?.usage;
        if (!usage) continue;
        const fresh = toInt(usage.uncachedInputTokens ?? usage.input_tokens);
        const cRead = toInt(usage.cacheReadTokens ?? usage.cache_read_tokens);
        const cWrite = toInt(usage.cacheWriteTokens ?? usage.cache_write_tokens);
        const outp = toInt(usage.outputTokens ?? usage.output_tokens);
        if (fresh + cRead + cWrite + outp === 0) continue;
        const seq = obj.seq ?? obj.id ?? (i + 1);
        upsertEvent(eventMap, makeEvent({
          dedupKey: `dsh:${sessionID}:${seq}`,
          ts: parseTs(obj.timestamp),
          cli: 'dsh',
          project,
          sessionID,
          model: obj?.data?.model || 'deepseek',
          freshInput: fresh,
          cacheRead: cRead,
          cacheWrite: cWrite,
          billableOutput: outp,
        }));
      }
    }
  }
  return { cli: 'dsh', displayName: 'DeepSeek Harness', rootPath: shortenPath(roots[0], homeDir), exists, recentFileCount: sessionCount };
}

function detectSpike(events, nowTs, hardFloorUnits = 50_000) {
  const winStart = nowTs - 300;
  const current = events.filter((e) => e.ts > winStart && e.ts <= nowTs);
  const currentTotal = current.reduce((s, e) => s + e.weightedUnits, 0);
  if (currentTotal < hardFloorUnits) return null;

  const sevenDaysAgo = nowTs - 7 * 86_400;
  const buckets = new Map();
  for (const e of events) {
    if (e.ts >= sevenDaysAgo && e.ts <= winStart) {
      const b = Math.floor(e.ts / 300);
      buckets.set(b, (buckets.get(b) || 0) + e.weightedUnits);
    }
  }
  const nonZero = [...buckets.values()].filter((v) => v > 0).sort((a, b) => a - b);
  let p50;
  if (nonZero.length === 0) {
    p50 = hardFloorUnits / 3;
  } else {
    const mid = Math.floor(nonZero.length / 2);
    p50 = nonZero.length % 2 === 1 ? nonZero[mid] : (nonZero[mid - 1] + nonZero[mid]) / 2;
  }
  const threshold = Math.max(3 * p50, hardFloorUnits);
  if (currentTotal < threshold) return null;
  const multiplier = p50 > 0 ? currentTotal / p50 : 3;

  const bySession = new Map();
  for (const e of current) {
    const arr = bySession.get(e.sessionID) || [];
    arr.push(e);
    bySession.set(e.sessionID, arr);
  }
  let topSessionID = null;
  let topEvents = [];
  let bestSum = -1;
  for (const [sid, list] of bySession.entries()) {
    const sum = list.reduce((s, e) => s + e.weightedUnits, 0);
    if (sum > bestSum) { bestSum = sum; topSessionID = sid; topEvents = list; }
  }
  topEvents.sort((a, b) => a.ts - b.ts);
  const sample = topEvents[topEvents.length - 1];
  if (!sample) return null;

  const recent3m = topEvents.filter((e) => e.ts > nowTs - 180);
  if (recent3m.length >= 8) {
    const avgOut = recent3m.reduce((s, e) => s + e.billableOutput, 0) / recent3m.length;
    const ctx = recent3m.map((e) => e.freshInput + e.cacheRead);
    const monotonic = ctx.every((v, i) => i === 0 || ctx[i - 1] <= v);
    if (avgOut < 400 && monotonic) {
      return {
        windowStart: winStart, windowEnd: nowTs, multiplier,
        topCLI: sample.cli, topProject: sample.project, topSessionID,
        reason: 'RETRY_LOOP',
        summary: `3 分钟内连续重试 ${recent3m.length} 次且输出极短，疑似卡在报错循环`,
      };
    }
  }

  const curFresh = current.reduce((s, e) => s + e.freshInput, 0);
  const curRead = current.reduce((s, e) => s + e.cacheRead, 0);
  const curWrite = current.reduce((s, e) => s + e.cacheWrite, 0);
  const curInputTotal = curFresh + curRead + curWrite;
  if (curInputTotal > 0) {
    const writeRatio = curWrite / curInputTotal;
    const curHit = curRead / curInputTotal;
    const prior30m = events.filter((e) => e.sessionID === topSessionID && e.ts > nowTs - 2100 && e.ts <= winStart);
    const priorRead = prior30m.reduce((s, e) => s + e.cacheRead, 0);
    const priorTotal = prior30m.reduce((s, e) => s + e.freshInput + e.cacheRead + e.cacheWrite, 0);
    const priorHit = priorTotal > 0 ? priorRead / priorTotal : 1;
    if (writeRatio >= 0.4 && (priorHit - curHit) >= 0.3) {
      return {
        windowStart: winStart, windowEnd: nowTs, multiplier,
        topCLI: sample.cli, topProject: sample.project, topSessionID,
        reason: 'CACHE_MISS',
        summary: `缓存写入占比达 ${Math.round(writeRatio * 100)}%，提示词缓存疑似失效重算`,
      };
    }
  }

  if (topEvents.length >= 3) {
    const tail = topEvents.slice(-3).map((e) => e.freshInput + e.cacheRead);
    if (tail.every((v) => v >= 120_000) && tail[0] <= tail[1] && tail[1] < tail[2]) {
      return {
        windowStart: winStart, windowEnd: nowTs, multiplier,
        topCLI: sample.cli, topProject: sample.project, topSessionID,
        reason: 'CONTEXT_BLOAT',
        summary: `单会话上下文已达 ${Math.floor(tail[2] / 1000)}K 且持续膨胀，建议 /compact 或新开会话`,
      };
    }
  }

  if (bySession.size >= 3) {
    const ranked = [...bySession.values()]
      .sort((a, b) => b.reduce((s, e) => s + e.weightedUnits, 0) - a.reduce((s, e) => s + e.weightedUnits, 0))
      .slice(0, 2)
      .map((l) => `${l[0].cli} @ ${l[0].project}`)
      .join('、');
    return {
      windowStart: winStart, windowEnd: nowTs, multiplier,
      topCLI: sample.cli, topProject: sample.project, topSessionID,
      reason: 'PARALLEL_BURST',
      summary: `${bySession.size} 个会话并行消耗（主力：${ranked}）`,
    };
  }
  return null;
}

export async function scanLocalUsage({ env = process.env, now = new Date(), lookbackDays = 7 } = {}) {
  const homeDir = resolveHome(env);
  const nowTs = now.getTime() / 1000;
  const cutoffTs = nowTs - Math.max(1, lookbackDays) * 86_400;
  const cutoffMs = cutoffTs * 1000;

  const eventMap = new Map();
  const rawMeta = [
    scanClaude(eventMap, homeDir, env, cutoffMs),
    scanCodex(eventMap, homeDir, env, cutoffMs),
    scanGemini(eventMap, homeDir, env, cutoffMs),
    await scanOpenCode(eventMap, homeDir, env, cutoffMs),
    scanGrokBuild(eventMap, homeDir, env, cutoffMs),
    scanDeepSeekHarness(eventMap, homeDir, env, cutoffMs),
  ];

  const events = [...eventMap.values()].filter((e) => e.ts >= cutoffTs && e.ts <= nowTs);
  const win15 = events.filter((e) => e.ts > nowTs - 900);
  const win60 = events.filter((e) => e.ts > nowTs - 3600);
  const win24h = events.filter((e) => e.ts > nowTs - 86_400);

  const sum15 = win15.reduce((s, e) => s + e.weightedUnits, 0);
  const sum60 = win60.reduce((s, e) => s + e.weightedUnits, 0);
  const rate15 = sum15 * 4;
  const activeRate = 0.6 * rate15 + 0.4 * sum60;
  const spike = detectSpike(events, nowTs);
  const status = sum15 <= 0 ? 'idle' : spike ? 'burn' : 'safe';

  const total24hUnits = win24h.reduce((s, e) => s + e.weightedUnits, 0);
  const byCLI24h = new Map();
  for (const e of win24h) {
    const list = byCLI24h.get(e.cli) || [];
    list.push(e);
    byCLI24h.set(e.cli, list);
  }
  const cliShares = [...byCLI24h.entries()]
    .map(([cli, list]) => {
      const units = list.reduce((s, e) => s + e.weightedUnits, 0);
      return { cli, weightedUnits: units, sharePercent: total24hUnits > 0 ? (units / total24hUnits) * 100 : 0 };
    })
    .sort((a, b) => b.weightedUnits - a.weightedUnits || a.cli.localeCompare(b.cli));

  const totalFreshInput24h = win24h.reduce((s, e) => s + e.freshInput, 0);
  const totalCacheRead24h = win24h.reduce((s, e) => s + e.cacheRead, 0);
  const totalCacheWrite24h = win24h.reduce((s, e) => s + e.cacheWrite, 0);
  const totalOutput24h = win24h.reduce((s, e) => s + e.billableOutput, 0);
  const totalIn24h = totalFreshInput24h + totalCacheRead24h + totalCacheWrite24h;
  const overallCacheHitPercent = totalIn24h > 0 ? (totalCacheRead24h / totalIn24h) * 100 : null;

  const byProj = new Map();
  for (const e of win24h) {
    if (!e.project || e.project === 'unknown') continue;
    const key = `${e.project}\0${e.cli}`;
    const cur = byProj.get(key) || { project: e.project, cli: e.cli, weightedUnits: 0, requestCount: 0 };
    cur.weightedUnits += e.weightedUnits;
    cur.requestCount += 1;
    byProj.set(key, cur);
  }
  const topProjects24h = [...byProj.values()]
    .sort((a, b) => b.weightedUnits - a.weightedUnits || a.project.localeCompare(b.project))
    .slice(0, 3);

  const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const dailyTrend7d = [];
  for (let offset = -6; offset <= 0; offset += 1) {
    const start = new Date(todayStart.getTime() + offset * 86_400_000);
    const end = new Date(start.getTime() + 86_400_000);
    const lo = start.getTime() / 1000;
    const hi = end.getTime() / 1000;
    const dayEvents = events.filter((e) => e.ts >= lo && e.ts < hi);
    dailyTrend7d.push({
      dayLabel: offset === 0 ? '今' : `${start.getMonth() + 1}/${start.getDate()}`,
      weightedUnits: dayEvents.reduce((s, e) => s + e.weightedUnits, 0),
      requestCount: dayEvents.length,
      isToday: offset === 0,
    });
  }

  const diagnostics = rawMeta.map((item) => {
    const cli7d = events.filter((e) => e.cli === item.cli);
    const cli24h = cli7d.filter((e) => e.ts > nowTs - 86_400);
    return {
      ...item,
      events24h: cli24h.length,
      events7d: cli7d.length,
    };
  });

  return {
    generatedAt: nowTs,
    lookbackDays,
    report: {
      activeRatePerHour: activeRate,
      rate15mPerHour: rate15,
      rate60mPerHour: sum60,
      status,
      cliShares,
      totalRequests24h: win24h.length,
      totalFreshInput24h,
      totalCacheRead24h,
      totalCacheWrite24h,
      totalOutput24h,
      overallCacheHitPercent,
      topProjects24h,
      dailyTrend7d,
      spike,
    },
    diagnostics,
  };
}

function fmtTokens(n) {
  if (n >= 1e6) return `${(n / 1e6).toFixed(1)}M`;
  if (n >= 1e3) return `${(n / 1e3).toFixed(1)}K`;
  return String(n);
}

const CLI_NAMES = {
  claude: 'Claude', codex: 'Codex', gemini: 'Gemini',
  opencode: 'OpenCode', grok_cli: 'Grok CLI', dsh: 'DeepSeek',
};

const STATUS_NAMES = {
  burn: '消耗偏高', watch: '偏快', safe: '平稳', idle: '静默',
};

export function formatUsageReport(result) {
  const { report, diagnostics, lookbackDays } = result;
  const lines = [];
  lines.push(`余量 · 本机 CLI 用量报告（近 24h / ${lookbackDays}d）  状态：${STATUS_NAMES[report.status] || report.status}`);
  if (report.totalRequests24h > 0) {
    const hit = report.overallCacheHitPercent != null ? ` · 缓存命中 ${Math.round(report.overallCacheHitPercent)}%` : '';
    lines.push(`24h 汇总：净输入 ${fmtTokens(report.totalFreshInput24h)} · 输出 ${fmtTokens(report.totalOutput24h)}${hit} · 共 ${report.totalRequests24h} 次`);
  } else {
    lines.push('24h 汇总：暂无新调用');
  }
  if (report.cliShares.length > 0) {
    lines.push(`跨 CLI 占比：${report.cliShares.map((s) => `${CLI_NAMES[s.cli] || s.cli} ${Math.round(s.sharePercent)}%`).join(' | ')}`);
  }
  if (report.topProjects24h.length > 0) {
    lines.push(`活跃项目 Top ${report.topProjects24h.length}：${report.topProjects24h.map((p) => `${p.project} (${CLI_NAMES[p.cli] || p.cli} ${p.requestCount}次)`).join(', ')}`);
  }
  if (report.dailyTrend7d.length > 0) {
    lines.push(`近 7 天调用：${report.dailyTrend7d.map((d) => `${d.dayLabel}:${d.requestCount}`).join('  ')}`);
  }
  if (report.spike) {
    lines.push(`⚠ 异常爆量：近 5m 激增 ${report.spike.multiplier.toFixed(1)}x · ${CLI_NAMES[report.spike.topCLI] || report.spike.topCLI} @ ${report.spike.topProject} · ${report.spike.summary}`);
  }
  lines.push('');
  lines.push('6 端只读日志诊断：');
  for (const item of diagnostics) {
    let state;
    if (!item.exists) state = '未检测到目录';
    else if (item.events24h > 0) state = `24h ${item.events24h}次 / 7d ${item.events7d}次`;
    else if (item.events7d > 0) state = `7d ${item.events7d}次 (24h 静默)`;
    else if (item.recentFileCount > 0) state = `${item.recentFileCount}个日志 / 无新用量`;
    else state = '近 7 天无新日志';
    lines.push(`  - ${item.displayName}: ${state}  [${item.rootPath}]`);
  }
  return lines.join('\n');
}
