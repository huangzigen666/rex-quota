import assert from 'node:assert/strict';
import test from 'node:test';
import { parseArgs, run, VERSION } from '../scripts/quota-cli-lib.mjs';
import { doctor, parseAgyUsage, resolveExecutable } from '../scripts/quota-portable.mjs';

const snapshot = (id, extra = {}) => ({
  id, name: id, status: 'LIVE', source: 'fixture', observedAt: 1000,
  note: '', windows: [], ...extra,
});

const agyFixture = {
  status: 'SUCCESS', num_turns: 0,
  command: {
    name: 'usage',
    data: {
      groups: [
        { name: 'Gemini Models', buckets: [
          { id: 'gemini-weekly', window: 'weekly', remaining_fraction: 0.99, reset_time: '2030-01-01T00:00:00Z' },
          { id: 'gemini-5h', window: '5h', remaining_fraction: 0.97, reset_time: '2030-01-01T00:00:00Z' },
        ] },
        { name: 'Claude and GPT models', buckets: [
          { id: '3p-weekly', window: 'weekly', remaining_fraction: 0, reset_time: '2030-01-02T00:00:00Z' },
          { id: '3p-5h', window: '5h', disabled: true, remaining_fraction: 1 },
        ] },
        { name: 'Gemini 4 Argon', buckets: [
          { id: 'gemini-argon-wtu-weekly', window: 'weekly', remaining_fraction: 0, reset_time: '2030-01-03T00:00:00Z' },
        ] },
      ],
    },
  },
};

test('parseArgs defaults to every provider and accepts a single provider', () => {
  assert.deepEqual(parseArgs([]).providers, ['claude', 'codex', 'agy', 'grok', 'deepseek']);
  const args = parseArgs(['read', '--provider', 'deepseek', '--json']);
  assert.deepEqual(args, { command: 'read', providers: ['deepseek'], json: true, help: false });
  assert.throws(() => parseArgs(['read', '--provider', 'nope']), /未知 provider/);
  assert.throws(() => parseArgs(['read', '--wat']), /未知参数/);
});

test('parseAgyUsage preserves all rows without inferred binding or sharing', () => {
  const agy = parseAgyUsage(agyFixture, 1000, 'Gemini 4 Argon (High)');
  assert.equal(agy.id, 'agy');
  assert.equal(agy.observedAt, 1000);
  assert.equal(agy.windows.length, 5);
  const argon = agy.windows.find(window => window.bucketID === 'gemini-argon-wtu-weekly');
  assert.equal(argon.label, 'Gemini 4 Argon · 本周');
  assert.equal(argon.remainingPercent, 0);
  assert.equal(argon.windowMinutes, 10080);
  assert.equal(argon.resetsAt, Date.parse('2030-01-03T00:00:00Z') / 1000);
  assert.equal(agy.windows.find(window => window.bucketID === '3p-5h').disabled, true);
  assert.equal(agy.primaryWindowID, null);
  assert.match(agy.note, /配置模型.*未确认对应额度/);
  assert.doesNotMatch(agy.note, /组间独立/);
});

test('parseAgyUsage distinguishes empty, local duplicates and partial errors', () => {
  assert.throws(() => parseAgyUsage({ ...agyFixture, num_turns: 1 }), /INVALID_USAGE/);
  assert.deepEqual(parseAgyUsage({ status: 'SUCCESS', num_turns: 0, command: { name: 'usage', data: { groups: [] } } }).windows, []);
  const duplicate = structuredClone(agyFixture);
  duplicate.command.data.groups[0].buckets.push({ id: 'gemini-5h', window: 'new-cycle', remaining_fraction: 0.5 });
  const rows = parseAgyUsage(duplicate).windows;
  assert.equal(rows.length, 6);
  assert.equal(new Set(rows.map(w => w.id)).size, 6);
  assert.equal(rows[2].rawPeriod, 'new-cycle');
  for (const value of [true, '0.5', -1, 2]) {
    const invalid = structuredClone(agyFixture);
    invalid.command.data.groups[0].buckets[0].remaining_fraction = value;
    const parsed = parseAgyUsage(invalid);
    assert.equal(parsed.windows.length, 4);
    assert.equal(parsed.agyIssues.length, 1);
    assert.equal(parsed.primaryWindowID, null);
  }
});

test('AGY reset validation rejects trailing data and invalid offsets', () => {
  for (const reset_time of ['2030-01-01T00:00:00Zx', '2030-01-01T00:00:00+24:00', '2030-01-01T00:00:00Z\n']) {
    const input = structuredClone(agyFixture);
    input.command.data.groups[0].buckets[0].reset_time = reset_time;
    const result = parseAgyUsage(input, 1000);
    assert.equal(result.agyIssues.length, 1);
    assert.equal(result.windows.length, 4);
  }
});

test('AGY CLI keeps missing, disabled and partial states distinct', async () => {
  const input = structuredClone(agyFixture);
  input.command.data.groups[0].buckets[0].remaining_fraction = null;
  input.command.data.groups[0].buckets[1].remaining_fraction = true;
  const lines = [];
  await run(['read', '--provider', 'agy'], {
    readers: { agy: async () => parseAgyUsage(input, 1000) }, stdout: line => lines.push(line),
  });
  const text = lines.join('\n');
  assert.match(text, /—/);
  assert.match(text, /停用（含义未确认）/);
  assert.match(text, /部分记录无效/);
  assert.match(text, /未确认对应额度/);
});

test('run read --json emits only JSON with the requested providers', async () => {
  const lines = [];
  const code = await run(['read', '--provider', 'deepseek', '--json'], {
    readers: { deepseek: async () => snapshot('deepseek', { balance: '26.80', currency: 'CNY' }) },
    stdout: (line) => lines.push(line),
  });
  assert.equal(code, 0);
  const parsed = JSON.parse(lines.join('\n'));
  assert.equal(parsed.providers.length, 1);
  assert.equal(parsed.providers[0].id, 'deepseek');
  assert.equal(parsed.providers[0].balance, '26.80');
  assert.ok(Number.isFinite(parsed.generatedAt));
});

test('run read human output stays concise', async () => {
  const lines = [];
  const code = await run(['read', '--provider', 'codex'], {
    readers: { codex: async () => snapshot('codex', { windows: [{ id: 'w', label: '本周', remainingPercent: 42, windowMinutes: 10080 }] }) },
    stdout: (line) => lines.push(line),
  });
  assert.equal(code, 0);
  assert.match(lines.join('\n'), /codex/);
  assert.match(lines.join('\n'), /42%/);
});

test('run rejects unknown arguments with exit code 2', async () => {
  const errors = [];
  const code = await run(['read', '--provider', 'nope'], { stdout: () => {}, stderr: (line) => errors.push(line) });
  assert.equal(code, 2);
  assert.match(errors.join('\n'), /未知 provider/);
});

test('version and help are side-effect free', async () => {
  const versionLines = [];
  assert.equal(await run(['version'], { stdout: (line) => versionLines.push(line) }), 0);
  assert.match(versionLines.join('\n'), new RegExp(`quota ${VERSION}`));
  const helpLines = [];
  assert.equal(await run(['help'], { stdout: (line) => helpLines.push(line) }), 0);
  assert.match(helpLines.join('\n'), /quota read/);
});

test('failed DeepSeek read never echoes the API key', async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => { throw new Error('offline'); };
  try {
    const lines = [];
    const secret = 'sk-test-secret-value';
    const code = await run(['read', '--provider', 'deepseek', '--json'], {
      env: { PATH: process.env.PATH ?? '', DEEPSEEK_API_KEY: secret },
      stdout: (line) => lines.push(line),
    });
    assert.equal(code, 0);
    const output = lines.join('\n');
    assert.doesNotMatch(output, new RegExp(secret));
    const parsed = JSON.parse(output);
    assert.equal(parsed.providers[0].id, 'deepseek');
    assert.equal(parsed.providers[0].status, 'ERROR');
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('resolveExecutable finds node on this machine and fails closed otherwise', () => {
  assert.equal(resolveExecutable('definitely-not-a-real-cli-xyz', { env: { PATH: '' } }), null);
  const node = resolveExecutable('node', { env: process.env });
  assert.ok(node, 'node should resolve from PATH');
});

test('doctor reports the five providers without reading quota', () => {
  const report = doctor({ env: {}, exists: () => false, resolve: () => null });
  assert.equal(report.providers.length, 5);
  assert.deepEqual(report.providers.map((provider) => provider.id), ['claude', 'codex', 'agy', 'grok', 'deepseek']);
  assert.equal(typeof report.platform, 'string');
  assert.equal(typeof report.arch, 'string');
  assert.equal(report.providers.find((provider) => provider.id === 'grok').ready, false);
});
