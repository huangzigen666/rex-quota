#!/bin/zsh
# Public-release build: universal (arm64 + x86_64) app bundle and zip.
# Stable signing identity required; not notarized, first-open steps still apply.
set -eu
task_root="${0:A:h:h}"
cd "$task_root"
version="$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)"
scratch="$task_root/.build-universal"
app="$task_root/artifacts/余量 AI Quota Monitor-v$version.app"
zip="$task_root/artifacts/AI-Quota-Monitor-v$version-macos-universal.zip"
[[ ! -e "$app" && ! -e "$zip" ]] || { print -u2 'Refusing to overwrite an existing release artifact'; exit 1; }
identity="$(zsh "$task_root/scripts/signing-identity.sh")"
[[ -n "$identity" ]] || { print -u2 'A stable signing identity is required for release'; exit 1; }

swift build -c release --arch arm64 --arch x86_64 \
  --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  --build-system native --scratch-path "$scratch" \
  -Xswiftc -gnone -Xswiftc -debug-prefix-map -Xswiftc "$task_root=/build/rex-quota"

product="$scratch/out/Products/Release/RexQuota"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$product" "$app/Contents/MacOS/RexQuota"
xcrun strip -S -x "$app/Contents/MacOS/RexQuota"
python3 - "$app/Contents/MacOS/RexQuota" <<'PY'
import pathlib, sys
binary = pathlib.Path(sys.argv[1]).read_bytes()
if b'/Users/' in binary:
    raise SystemExit('Release binary contains a private build path')
PY
cp packaging/Info.plist "$app/Contents/Info.plist"
zsh "$task_root/scripts/build-icons.sh"
cp "$task_root/artifacts/icons/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp Sources/RexQuota/Resources/*.png "$app/Contents/Resources/"
cp scripts/install.sh "$app/Contents/Resources/install.sh"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
team="$(codesign -dv "$app" 2>&1 | /usr/bin/grep '^TeamIdentifier=' | /usr/bin/cut -d= -f2)"
[[ "$team" == "MS5XU6JBSM" ]] || { print -u2 'Release signing team mismatch'; exit 1; }
lipo -info "$app/Contents/MacOS/RexQuota"

# Both slices use synthetic-only startup; deny personal provider data and network.
python3 - "$task_root" "$app" <<'PY'
import pathlib, subprocess, sys, tempfile
root, app = map(pathlib.Path, sys.argv[1:])
home = pathlib.Path.home()
paths = [home / '.gemini', home / '.codex', home / '.claude', home / 'Library/Application Support/RexQuota']
quoted = ' '.join('(subpath "' + str(p) + '")' for p in paths)
profile = '(version 1)(allow default)(deny network*)(deny file-read* ' + quoted + ')(deny file-write* ' + quoted + ')(deny process-exec (literal "/usr/bin/security"))'
for architecture in ('arm64', 'x86_64'):
    state = pathlib.Path(tempfile.mkdtemp(prefix='release-ui-' + architecture + '-', dir=root / 'artifacts'))
    command = ['/usr/bin/sandbox-exec', '-p', profile, '/usr/bin/arch', '-' + architecture,
               str(app / 'Contents/MacOS/RexQuota'), '--offline-agy', '--verify-agy-ui-followup', '--state-directory', str(state)]
    result = subprocess.run(command, capture_output=True, text=True, timeout=45)
    (state / 'stdout.log').write_text(result.stdout)
    (state / 'stderr.log').write_text(result.stderr)
    if result.returncode != 0:
        raise SystemExit(f'{architecture} isolated UI check failed: {result.returncode}; see {state}')
    print(f'{architecture} isolated UI check completed: {state}')
PY

# Ship a clean `余量 AI Quota Monitor.app` inside the zip; the artifacts bundle keeps the version.
stage="$task_root/.build-universal/package"
rm -rf "$stage"; mkdir -p "$stage"
ditto "$app" "$stage/余量 AI Quota Monitor.app"
# Preserve the already verified signature and binary bytes in the public package.
codesign --verify --deep --strict "$stage/余量 AI Quota Monitor.app"
ditto -c -k --keepParent "$stage/余量 AI Quota Monitor.app" "$zip"
echo "app: $app"
echo "zip: $zip"
shasum -a 256 "$zip"
stat -f '%z bytes' "$zip"
