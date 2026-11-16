import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, existsSync, readdirSync, rmSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';

const root = resolve(import.meta.dirname, '..');
const installer = join(root, 'scripts/install.sh');
// Read the pinned version instead of hard-coding it; a release bump must not
// silently turn the real-package checks into stale-version tests.
const installerVersion = readFileSync(installer, 'utf8').match(/local version="([^"]+)"/)?.[1];
assert.ok(installerVersion, 'installer must pin a version');
const archive = process.env.REXQUOTA_TEST_ARCHIVE || join(root, `artifacts/AI-Quota-Monitor-v${installerVersion}-macos-universal.zip`);
const realPackage = { skip: process.platform !== 'darwin' || !existsSync(archive) ? `Requires macOS and the verified v${installerVersion} release ZIP` : false };
const digest = (path) => createHash('sha256').update(readFileSync(path)).digest('hex');

function fixture(t, mode = 'valid') {
  const dir = mkdtempSync(join(tmpdir(), 'rexquota-installer-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const bin = join(dir, 'bin');
  mkdirSync(bin);
  const mock = (name, content) => writeFileSync(join(bin, name), `#!/bin/bash\n${content}\n`, { mode: 0o755 });
  mock('pgrep', 'exit 1');
  if (mode !== 'network') mock('curl', mode === 'download-failure' ? 'exit 22' : `while [[ $# -gt 0 ]]; do
  if [[ "$1" == --output ]]; then out="$2"; shift 2; else shift; fi
done
${mode === 'bad-hash' ? 'printf corrupted > "$out"' : '/bin/cp "$REXQUOTA_TEST_ARCHIVE" "$out"'}`);
  const env = { ...process.env, HOME: dir, TMPDIR: dir, PATH: `${bin}:${process.env.PATH}`, REXQUOTA_TEST_ARCHIVE: archive };
  const destination = join(dir, 'Applications', '余量 AI Quota Monitor.app');
  const legacyDestination = join(dir, 'Applications', '余量.app');
  const run = (...args) => spawnSync('/bin/bash', [installer, ...args], { env, encoding: 'utf8', timeout: 30000 });
  const writeApp = (target, id = 'local.rex.quota.preview') => {
    mkdirSync(join(target, 'Contents'), { recursive: true });
    writeFileSync(join(target, 'Contents/Info.plist'), `<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>${id}</string></dict></plist>`);
    writeFileSync(join(target, 'old-version-marker'), 'preserve me');
  };
  const previous = (id = 'local.rex.quota.preview') => writeApp(destination, id);
  const legacyPrevious = (id = 'local.rex.quota.preview') => writeApp(legacyDestination, id);
  const noTemporaryFiles = () => {
    assert.equal(readdirSync(dir).some(name => name.startsWith('rexquota-download.')), false);
    if (existsSync(join(dir, 'Applications'))) {
      assert.equal(readdirSync(join(dir, 'Applications')).some(name => name.startsWith('.rexquota-install')), false);
    }
  };
  return { dir, env, destination, legacyDestination, mock, run, previous, legacyPrevious, noTemporaryFiles };
}

test('bundle-installer.sh injects exactly one bundled_mode line', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'rexquota-bundle-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const bundle = join(dir, 'Test.app');
  mkdirSync(join(bundle, 'Contents/Resources'), { recursive: true });
  const result = spawnSync('/bin/zsh', [join(root, 'scripts/bundle-installer.sh'), bundle], { encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
  const bundled = readFileSync(join(bundle, 'Contents/Resources/install.sh'), 'utf8');
  assert.equal(bundled.includes('local bundled_mode=1'), true);
  const source = readFileSync(installer, 'utf8');
  const restored = bundled.replace(/^ {2}local bundled_mode=1 .*$/m, '  local bundled_mode=0');
  assert.equal(restored, source, 'bundled copy must differ only by the bundled_mode value');
  assert.equal(bundled.split('\n').length, source.split('\n').length, 'no lines may be added or removed');
});

test('help and version do not create an installation', (t) => {
  const f = fixture(t);
  assert.equal(f.run('--version').stdout.trim(), installerVersion);
  assert.match(f.run('--help').stdout, /默认：~\/Applications\/余量 AI Quota Monitor.app/);
  assert.equal(existsSync(f.destination), false);
});

test('unsupported OS stops before downloading', (t) => {
  const f = fixture(t);
  f.mock('uname', 'printf "Linux\\n"');
  const result = f.run();
  assert.equal(result.status, 1);
  assert.match(result.stderr, /仅支持 macOS/);
  assert.equal(existsSync(f.destination), false);
});

test('running app is not replaced', { skip: process.platform !== 'darwin' }, (t) => {
  const f = fixture(t);
  f.previous();
  // The process reports the destination we are about to replace.
  f.mock('pgrep', 'printf "4242\\n"; exit 0');
  f.mock('ps', `printf '%s\\n' "${join(f.destination, 'Contents/MacOS/RexQuota')}"; exit 0`);
  assert.match(f.run().stderr, /正在从 .*运行，请先退出/);
  assert.equal(readFileSync(join(f.destination, 'old-version-marker'), 'utf8'), 'preserve me');
});

test('a copy running from another directory does not block install', { skip: process.platform !== 'darwin' }, (t) => {
  const f = fixture(t);
  f.previous();
  f.mock('pgrep', 'printf "4242\\n"; exit 0');
  f.mock('ps', `printf '%s\\n' "${join(f.dir, 'elsewhere/Other.app/Contents/MacOS/RexQuota')}"; exit 0`);
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(existsSync(join(f.destination, 'old-version-marker')), false);
  f.noTemporaryFiles();
});

test('a symbolic-link destination is not followed', { skip: process.platform !== 'darwin' }, (t) => {
  const f = fixture(t);
  mkdirSync(join(f.dir, 'Applications'));
  symlinkSync(join(f.dir, 'unrelated'), f.destination);
  assert.match(f.run().stderr, /软链接/);
  assert.equal(existsSync(join(f.dir, 'unrelated')), false);
});

test('an unrelated app is not overwritten', { skip: process.platform !== 'darwin' }, (t) => {
  const f = fixture(t);
  f.previous('other.vendor.app');
  assert.match(f.run().stderr, /属于其他应用/);
  assert.equal(readFileSync(join(f.destination, 'old-version-marker'), 'utf8'), 'preserve me');
});

for (const mode of ['download-failure', 'bad-hash']) {
  test(`${mode} preserves the existing app and cleans temporary files`, { skip: process.platform !== 'darwin' }, (t) => {
    const f = fixture(t, mode);
    f.previous();
    const result = f.run();
    assert.notEqual(result.status, 0);
    if (mode === 'bad-hash') assert.match(result.stderr, /SHA-256 不匹配/);
    assert.equal(readFileSync(join(f.destination, 'old-version-marker'), 'utf8'), 'preserve me');
    f.noTemporaryFiles();
  });
}

test('invalid signature preserves the existing app', realPackage, (t) => {
  const f = fixture(t);
  f.previous();
  f.mock('codesign', 'exit 1');
  assert.match(f.run().stderr, /签名校验未通过/);
  assert.equal(readFileSync(join(f.destination, 'old-version-marker'), 'utf8'), 'preserve me');
  f.noTemporaryFiles();
});

test('fresh install verifies and copies the real signed release', realPackage, (t) => {
  const f = fixture(t);
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.ok(result.stdout.includes(`已安装余量 AI Quota Monitor v${installerVersion}`), result.stdout);
  assert.equal(digest(join(f.destination, 'Contents/Resources/AppIcon.icns')), digest(join(root, 'artifacts/icons/AppIcon.icns')));
  assert.equal(spawnSync('codesign', ['--verify', '--deep', '--strict', f.destination]).status, 0);
  f.noTemporaryFiles();
});

test('upgrade replaces only the app and retains external preferences', realPackage, (t) => {
  const f = fixture(t);
  f.previous();
  mkdirSync(join(f.dir, 'Library/Application Support/RexQuota'), { recursive: true });
  const cache = join(f.dir, 'Library/Application Support/RexQuota/sentinel');
  writeFileSync(cache, 'untouched');
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(existsSync(join(f.destination, 'old-version-marker')), false);
  assert.equal(readFileSync(cache, 'utf8'), 'untouched');
  f.noTemporaryFiles();
});

test('failed replacement restores the old app', realPackage, (t) => {
  const f = fixture(t);
  f.previous();
  f.mock('mv', 'if [[ "$1" == *"/余量 AI Quota Monitor.app" ]]; then exit 73; fi\nexec /bin/mv "$@"');
  const result = f.run();
  assert.equal(result.status, 73, result.stderr);
  assert.equal(readFileSync(join(f.destination, 'old-version-marker'), 'utf8'), 'preserve me');
  f.noTemporaryFiles();
});

test('archive mode installs a local verified package without network', realPackage, (t) => {
  const f = fixture(t);
  const result = f.run('--archive', archive, '--sha256', digest(archive), '--expected-version', installerVersion);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(digest(join(f.destination, 'Contents/Resources/AppIcon.icns')), digest(join(root, 'artifacts/icons/AppIcon.icns')));
  f.noTemporaryFiles();
});

test('bundled mode installs without a pinned hash', realPackage, (t) => {
  const f = fixture(t);
  const result = f.run('--bundled', '--archive', archive, '--expected-version', installerVersion);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(existsSync(f.destination), true);
  f.noTemporaryFiles();
});

test('--bundled still rejects an explicit wrong hash', realPackage, (t) => {
  const f = fixture(t);
  const result = f.run('--bundled', '--archive', archive, '--sha256', '0'.repeat(64), '--expected-version', installerVersion);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /SHA-256 不匹配/);
  assert.equal(existsSync(f.destination), false);
  f.noTemporaryFiles();
});

test('a local archive without --bundled is still checked against the pin', realPackage, (t) => {
  const f = fixture(t);
  const tampered = join(f.dir, 'tampered.zip');
  const bytes = readFileSync(archive);
  bytes[bytes.length - 1] ^= 0xff;
  writeFileSync(tampered, bytes);
  const result = f.run('--archive', tampered, '--expected-version', installerVersion);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /SHA-256 不匹配/);
  assert.equal(existsSync(f.destination), false);
  f.noTemporaryFiles();
});

test('archive mode rejects a wrong expected version before installing', realPackage, (t) => {
  const f = fixture(t);
  const result = f.run('--archive', archive, '--sha256', digest(archive), '--expected-version', '9.9.9');
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /应用版本不匹配/);
  assert.equal(existsSync(f.destination), false);
  f.noTemporaryFiles();
});

test('archive mode rejects a bad hash before installing', realPackage, (t) => {
  const f = fixture(t);
  const result = f.run('--archive', archive, '--sha256', '0'.repeat(64), '--expected-version', installerVersion);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /SHA-256 不匹配/);
  assert.equal(existsSync(f.destination), false);
  f.noTemporaryFiles();
});

test('wait-pid waits for the current process to exit before installing', realPackage, async (t) => {
  const f = fixture(t);
  const child = spawn('/bin/sleep', ['1'], { stdio: 'ignore' });
  t.after(() => child.kill());
  await new Promise(resolve => setTimeout(resolve, 50));
  const started = Date.now();
  const result = f.run('--archive', archive, '--sha256', digest(archive), '--expected-version', installerVersion, '--wait-pid', String(child.pid));
  const elapsed = Date.now() - started;
  await new Promise(resolve => child.once('exit', resolve));
  assert.equal(result.status, 0, result.stderr);
  assert.ok(elapsed >= 800, `installer should wait for pid, elapsed=${elapsed}`);
  f.noTemporaryFiles();
});

test('legacy 余量.app is migrated to the new app name', realPackage, (t) => {
  const f = fixture(t);
  f.legacyPrevious();
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(existsSync(f.destination), true);
  assert.equal(existsSync(f.legacyDestination), false);
  assert.equal(existsSync(join(f.destination, 'old-version-marker')), false);
  assert.equal(digest(join(f.destination, 'Contents/Resources/AppIcon.icns')), digest(join(root, 'artifacts/icons/AppIcon.icns')));
  f.noTemporaryFiles();
});

test('failed replacement restores legacy 余量.app', realPackage, (t) => {
  const f = fixture(t);
  f.legacyPrevious();
  f.mock('mv', 'if [[ "$1" == *"/余量 AI Quota Monitor.app" ]]; then exit 73; fi\nexec /bin/mv "$@"');
  const result = f.run();
  assert.equal(result.status, 73, result.stderr);
  assert.equal(existsSync(f.legacyDestination), true);
  assert.equal(readFileSync(join(f.legacyDestination, 'old-version-marker'), 'utf8'), 'preserve me');
  assert.equal(existsSync(f.destination), false);
  f.noTemporaryFiles();
});

test('real HTTPS download installs the public signed release in isolation', {
  skip: process.platform !== 'darwin' || process.env.REXQUOTA_TEST_NETWORK !== '1'
    ? 'Opt in with REXQUOTA_TEST_NETWORK=1 on macOS' : false,
}, (t) => {
  const f = fixture(t, 'network');
  const result = f.run();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(digest(join(f.destination, 'Contents/Resources/AppIcon.icns')), digest(join(root, 'artifacts/icons/AppIcon.icns')));
  f.noTemporaryFiles();
});
