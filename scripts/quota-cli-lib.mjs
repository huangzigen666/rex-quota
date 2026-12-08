// Cross-platform CLI: `quota read`, `quota usage`, and `quota doctor`.
// The entry point (quota-cli.mjs) is a thin wrapper so tests can import run()
// without executing the CLI or touching the network.

import { createReaders, doctor as doctorReport, PROVIDER_IDS, readAll } from './quota-portable.mjs';
import { formatUsageReport, scanLocalUsage } from './quota-usage-portable.mjs';

export const VERSION = '0.1.0';

export const HELP = `quota — 余量跨平台 CLI（phase 1）

用法:
  quota read [--all | --provider <id> ...] [--json]
  quota usage [--days <1-30>] [--json]
  quota doctor [--json]
  quota version
  quota help

provider: ${PROVIDER_IDS.join(' | ')}

说明:
  read     只读本机 CLI / 凭据，输出与 macOS「余量」快照同构的 JSON
  usage    只读扫描本机 6 端 CLI 日志，输出近 24h 用量、7 天趋势与诊断
  doctor   检查本机 CLI、凭据与运行环境，不读取额度
  --json   机器可读输出（stdout 只有 JSON）
`;

const COMMANDS = new Set(['read', 'usage', 'doctor', 'version', 'help']);

function usageError(message) {
  const error = new Error(message);
  error.code = 'USAGE';
  return error;
}

export function parseArgs(argv) {
  const args = { command: 'read', providers: [], json: false, help: false };
  let index = 0;
  if (argv.length && !argv[0].startsWith('-') && COMMANDS.has(argv[0])) {
    args.command = argv[0];
    index = 1;
  }
  while (index < argv.length) {
    const token = argv[index];
    if (token === '--json') {
      args.json = true;
      index += 1;
    } else if (token === '--all') {
      index += 1;
    } else if (token === '--provider') {
      const value = argv[index + 1];
      if (!value || value.startsWith('-')) throw usageError('--provider 需要一个 provider id');
      if (!PROVIDER_IDS.includes(value)) throw usageError(`未知 provider: ${value}`);
      if (!args.providers.includes(value)) args.providers.push(value);
      index += 2;
    } else if (token === '--days') {
      const value = argv[index + 1];
      if (!value || !/^\d+$/.test(value)) throw usageError('--days 需要 1 到 30 之间的整数');
      const parsed = Number(value);
      if (parsed < 1 || parsed > 30) throw usageError('--days 需要 1 到 30 之间的整数');
      args.days = parsed;
      index += 2;
    } else if (token === '--help' || token === '-h') {
      args.help = true;
      index += 1;
    } else if (token === '--version') {
      args.command = 'version';
      index += 1;
    } else {
      throw usageError(`未知参数: ${token}`);
    }
  }
  if (args.command === 'read' && args.providers.length === 0) args.providers = [...PROVIDER_IDS];
  if (args.command === 'usage' && args.days == null) args.days = 7;
  return args;
}

function providerLine(provider) {
  const windows = provider.windows ?? [];
  const detail = windows.length
    ? windows.map((window) => {
      const value = window.remainingPercent;
      const text = window.disabled === true ? '停用（含义未确认）' : typeof value === 'number' && Number.isFinite(value) ? `${Math.round(value)}%` : '—';
      return `${window.label} ${text}`;
    }).join(' · ') + (provider.id === 'agy' ? ` · ${provider.note}` : '')
    : provider.balance ? `${provider.currency ?? ''} ${provider.balance}` : provider.note;
  const issues = provider.id === 'agy' && provider.agyIssues?.length ? ` · 部分记录无效：${provider.agyIssues.join('；')}` : '';
  return `${provider.id.padEnd(9)} ${String(provider.status).padEnd(12)} ${detail}${issues}`;
}

async function collect(ids, { env, readers }) {
  const active = readers ?? createReaders({ env });
  const values = await Promise.all(ids.map(async (id) => {
    try { return await active[id](); } catch { return null; }
  }));
  return { generatedAt: Date.now() / 1000, providers: values.filter(Boolean) };
}

export async function run(argv, {
  env = process.env,
  stdout = (line) => console.log(line),
  stderr = (line) => console.error(line),
  readers = null,
  usageScanner = null,
} = {}) {
  let args;
  try {
    args = parseArgs(argv);
  } catch (error) {
    stderr(error.message);
    stderr('运行 `quota help` 查看用法。');
    return 2;
  }
  if (args.help || args.command === 'help') {
    stdout(HELP.trimEnd());
    return 0;
  }
  if (args.command === 'version') {
    const runtime = process.versions.bun ? `bun ${process.versions.bun}` : `node ${process.versions.node}`;
    stdout(`quota ${VERSION} (${process.platform}/${process.arch}) · ${runtime}`);
    return 0;
  }
  if (args.command === 'usage') {
    const scanner = usageScanner ?? ((opts) => scanLocalUsage(opts));
    const result = await scanner({ env, lookbackDays: args.days });
    stdout(args.json ? JSON.stringify(result, null, 2) : formatUsageReport(result));
    return 0;
  }
  if (args.command === 'doctor') {
    const report = doctorReport({ env });
    stdout(args.json ? JSON.stringify(report, null, 2) : [...report.providers.map((p) => `${p.id.padEnd(9)} ${p.ready ? 'ready' : 'not-ready'}${p.executable ? ' · ' + p.executable : ''}${p.credential ? ' · credential' : ''}`), `${report.platform}/${report.arch} · ${report.runtime}`].join('\n'));
    return 0;
  }
  const snapshot = await collect(args.providers, { env, readers });
  if (args.json) {
    stdout(JSON.stringify(snapshot, null, 2));
    return 0;
  }
  stdout(`余量 · ${new Date(snapshot.generatedAt * 1000).toLocaleString()}`);
  for (const provider of snapshot.providers) stdout(providerLine(provider));
  return 0;
}

// Keeping these in the module makes them easy to exercise in tests.
export { createReaders, readAll, scanLocalUsage };
