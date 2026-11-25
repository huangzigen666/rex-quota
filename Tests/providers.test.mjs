import test from 'node:test';
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';
import { parseCodex, parseClaude, parseAgy, parseAgyObservation, parseDeepSeek, readCodex } from '../scripts/providers.mjs';

test('agy untouched Claude/GPT group (reset 1970 epoch) stays visible', () => {
  const result = parseAgyObservation([{ name: 'Claude and GPT models', buckets: [
    { id: '3p-weekly', window: 'weekly', remaining_fraction: 1, reset_time: '1970-01-01T00:00:00Z' },
    { id: '3p-5h', window: '5h', remaining_fraction: 1, reset_time: '1970-01-01T00:00:00Z' }] }], 1000, false);
  assert.equal(result.agyIssues.length, 0);
  assert.equal(result.windows.length, 2);
  assert.equal(result.windows[0].remainingPercent, 100);
  assert.equal(result.windows[0].resetsAt, null);
});

test('Codex protocol works with fragmented replies and no inference methods', async () => {
  const result = await readCodex({ command: process.execPath, prefix: [fileURLToPath(new URL('./fixtures/mock-codex.mjs', import.meta.url))], timeout: 3000 });
  assert.equal(result.status, 'LIVE');
  assert.equal(result.windows.find(w => w.windowMinutes === 300).remainingPercent, 87);
  assert.equal(result.windows.find(w => w.windowMinutes === 10080).remainingPercent, 27);
});
test('weekly-only Codex response never creates a five-hour allowance', () => {
  const result = parseCodex({ rateLimits: { primary: { usedPercent: 18, windowDurationMins: 10080, resetsAt: 2000000000 } } });
  assert.equal(result.windows.length, 1);
  assert.equal(result.windows[0].label, '本周');
  assert.equal(parseCodex({ rateLimits: {} }).status, 'UNSUPPORTED');
});
test('shared buckets are not duplicated by backward-compatible Codex view', () => {
  const bucket = { primary: { usedPercent: 25, windowDurationMins: 300 } };
  const result = parseCodex({ rateLimits: bucket, rateLimitsByLimitId: { codex: bucket } });
  assert.equal(result.windows.length, 1);
});
test('multiple Codex pools keep bucket names and the main headline', () => {
  const result = parseCodex({
    rateLimits: { limitId: 'codex', planType: 'prolite', primary: { usedPercent: 10, windowDurationMins: 10080 } },
    rateLimitsByLimitId: {
      codex: { limitId: 'codex', planType: 'prolite', primary: { usedPercent: 10, windowDurationMins: 10080 } },
      codex_bengalfox: { limitId: 'codex_bengalfox', limitName: 'GPT-5.3-Codex-Spark', primary: { usedPercent: 90, windowDurationMins: 300 } }
    }
  });
  assert.equal(result.windows.length, 2);
  assert.equal(result.primaryWindowID, 'codex:primary');
  assert.equal(result.name, 'ChatGPT');
  assert.equal(result.windows.find(w => w.id === 'codex:primary').label, 'Codex · 本周');
  assert.equal(result.windows.find(w => w.id === 'codex_bengalfox:primary').label, 'GPT-5.3-Codex-Spark · 5 小时');
  assert.equal(result.note, 'Codex 额度 · prolite');
});
test('malformed percentages and resets fail closed', () => {
  for (const value of [-1, 101, null, '12', NaN]) {
    assert.throws(() => parseCodex({ rateLimits: { primary: { usedPercent: value } } }));
  }
  assert.throws(() => parseClaude({ five_hour: { utilization: 12, resets_at: 'nonsense' } }));
});
test('Claude missing window stays missing; OAuth and native JSON both parse', () => {
  const a = parseClaude({ seven_day: { utilization: 31, resets_at: '2030-01-01T00:00:00Z' } });
  assert.equal(a.windows.length, 1);
  assert.equal(a.windows[0].remainingPercent, 69);
  const b = parseClaude({ rate_limits: { five_hour: { used_percentage: 23.5, resets_at: 1900000000 } } }, 1200, true);
  assert.equal(b.status, 'SNAPSHOT');
  assert.equal(b.observedAt, 1200);
  assert.equal(b.windows[0].remainingPercent, 76.5);
});
test('agy model bucket without duration is not assumed to be five-hour', () => {
  const result = parseAgy({ quota: { 'gemini-pro': { remaining_fraction: 0.18, reset_time: '2030-01-01T00:00:00Z' } } }, 1000);
  assert.equal(result.status, 'SNAPSHOT');
  assert.equal(result.windows[0].windowMinutes, null);
  assert.equal(result.windows[0].remainingPercent, 18);
  const invalid = parseAgy({ quota: { model: { remaining_fraction: 1.1 } } });
  assert.equal(invalid.windows.length, 0);
  assert.equal(invalid.agyIssues.length, 1);
});
test('DeepSeek decimal balance retains precision and never becomes a percentage', () => {
  const result = parseDeepSeek({ is_available: true, balance_infos: [{ currency: 'CNY', total_balance: '0.00001234' }] });
  assert.equal(result.balance, '0.00001234');
  assert.deepEqual(result.windows, []);
  assert.throws(() => parseDeepSeek({ balance_infos: [{ currency: 'CNY', total_balance: '-1' }] }));
});
