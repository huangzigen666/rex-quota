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

test('parseAgyUsage keeps the independent Argon bucket and drops disabled buckets', () => {
  const agy = parseAgyUsage(agyFixture, 1000);
  assert.equal(agy.id, 'agy');
  assert.equal(agy.observedAt, 1000);
  assert.equal(agy.windows.length, 4);
  const argon = agy.windows.find((window) => window.id === 'gemini-argon-wtu-weekly');
  assert.equal(argon.label, 'Gemini 4 Argon · 本周');
  assert.equal(argon.remainingPercent, 0);
  assert.equal(argon.windowMinutes, 10080);
  assert.equal(argon.resetsAt, Date.parse('2030-01-03T00:00:00Z') / 1000);
  assert.equal(agy.windows.some((window) => window.id === '3p-5h'), false);
  assert.match(agy.note, /组内共享，组间独立/);
});

test('parseAgyUsage rejects malformed or duplicate buckets', () => {
  assert.throws(() => parseAgyUsage({ ...agyFixture, num_turns: 1 }), /INVALID_USAGE/);
  assert.throws(() => parseAgyUsage({ status: 'SUCCESS', num_turns: 0, command: { name: 'usage', data: { groups: [] } } }), /INVALID_USAGE/);
  const duplicate = structuredClone(agyFixture);
  duplicate.command.data.groups[0].buckets.push({ id: 'gemini-5h', window: '5h', remaining_fraction: 0.5 });
  assert.throws(() => parseAgyUsage(duplicate), /INVALID_USAGE/);
  const invalid = structuredClone(agyFixture);
  invalid.command.data.groups[0].buckets[0].remaining_fraction = 2;
  assert.throws(() => parseAgyUsage(invalid), /INVALID_USAGE/);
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
  const report = doctor({ env: { PATH: process.env.PATH ?? '' } });
  assert.equal(report.providers.length, 5);
  assert.deepEqual(report.providers.map((provider) => provider.id), ['claude', 'codex', 'agy', 'grok', 'deepseek']);
  assert.equal(typeof report.platform, 'string');
  assert.equal(typeof report.arch, 'string');
  assert.equal(report.providers.find((provider) => provider.id === 'grok').ready, false);
});
