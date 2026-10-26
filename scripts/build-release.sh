#!/bin/zsh
# Public-release build: universal (arm64 + x86_64) app bundle and zip.
# Stable identity when available; not notarized, first-open steps still apply.
set -eu
task_root="${0:A:h:h}"
cd "$task_root"
version="$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)"
scratch="$task_root/.build-universal"
app="$task_root/artifacts/余量 AI Quota Monitor-v$version.app"
zip="$task_root/artifacts/AI-Quota-Monitor-v$version-macos-universal.zip"

swift build -c release --arch arm64 --arch x86_64 \
  --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  --build-system native --scratch-path "$scratch"

product="$scratch/out/Products/Release/RexQuota"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$product" "$app/Contents/MacOS/RexQuota"
cp packaging/Info.plist "$app/Contents/Info.plist"
zsh "$task_root/scripts/build-icons.sh"
cp "$task_root/artifacts/icons/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp Sources/RexQuota/Resources/antigravity-logo.png "$app/Contents/Resources/antigravity-logo.png"
cp Sources/RexQuota/Resources/grok-bot-icon.png "$app/Contents/Resources/grok-bot-icon.png"
cp scripts/install.sh "$app/Contents/Resources/install.sh"
identity="$(zsh "$task_root/scripts/signing-identity.sh")"
if [[ -n "$identity" ]]; then
  codesign --force --sign "$identity" "$app"
  echo "local app signed with stable identity: $identity"
else
  codesign --force --sign - "$app"
  echo "local app signed ad-hoc: no stable code-signing identity found"
fi
lipo -info "$app/Contents/MacOS/RexQuota"

# Both slices must pass the synthetic widget check: arm64 natively, x86_64 via Rosetta.
"$app/Contents/MacOS/RexQuota" --verify-widget --demo --state-directory "$task_root/evidence/widget-release-arm" >/dev/null
arch -x86_64 "$app/Contents/MacOS/RexQuota" --verify-widget --demo --state-directory "$task_root/evidence/widget-release-intel" >/dev/null

# Ship a clean `余量 AI Quota Monitor.app` inside the zip; the artifacts bundle keeps the version.
stage="$task_root/.build-universal/package"
rm -rf "$stage"; mkdir -p "$stage"
ditto "$app" "$stage/余量 AI Quota Monitor.app"
# The public zip shares the local stable identity so saved keychain items
# survive app updates; only a machine without a stable identity falls back.
if [[ -n "$identity" ]]; then
  codesign --force --sign "$identity" "$stage/余量 AI Quota Monitor.app"
  echo "public zip signed with stable identity: $identity"
else
  codesign --force --sign - "$stage/余量 AI Quota Monitor.app"
  echo "public zip signed ad-hoc: no stable code-signing identity found"
fi
rm -f "$zip"
ditto -c -k --keepParent "$stage/余量 AI Quota Monitor.app" "$zip"
echo "app: $app"
echo "zip: $zip"
shasum -a 256 "$zip"
stat -f '%z bytes' "$zip"
