#!/bin/zsh
# Developer ID signing + Apple notarization for the public release.
# Until a Developer ID Application identity and notarytool profile exist this
# script stops at --check; the ad-hoc build-release.sh remains the fallback.
set -eu
task_root="${0:A:h:h}"
cd "$task_root"
version="$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)"
profile="${NOTARY_PROFILE:-rexquota-notary}"
identity="${DEVELOPER_ID:-}"

if [[ -z "$identity" ]]; then
  identity="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)"
fi

have_profile=0
if xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
  have_profile=1
fi

if [[ "${1:-}" == "--check" ]]; then
  echo "version:        $version"
  echo "identity:       ${identity:-MISSING}"
  if [[ "$have_profile" -eq 1 ]]; then
    echo "notary profile: $profile (ok)"
  else
    echo "notary profile: missing ($profile)"
  fi
  if [[ -z "$identity" ]]; then
    echo "BLOCKED: 需要 “Developer ID Application” 证书；当前钥匙串只有 Apple Development。"
  fi
  if [[ "$have_profile" -eq 0 ]]; then
    echo "BLOCKED: 需要 notarytool 凭据（xcrun notarytool store-credentials $profile ...），见 docs/NOTARIZATION.md。"
  fi
  if [[ -n "$identity" && "$have_profile" -eq 1 ]]; then echo "READY"; else echo "NOT_READY"; fi
  exit 0
fi

[[ -n "$identity" ]] || { echo "Missing Developer ID Application identity. Run: scripts/notarize.sh --check"; exit 2; }
[[ "$have_profile" -eq 1 ]] || { echo "Missing notarytool profile '$profile'. See docs/NOTARIZATION.md"; exit 2; }

scratch="$task_root/.build-universal"
swift build -c release --arch arm64 --arch x86_64 \
  --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  --build-system native --scratch-path "$scratch"

stage="$scratch/notarize"
app="$stage/余量 AI Quota Monitor.app"
rm -rf "$stage"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$scratch/out/Products/Release/RexQuota" "$app/Contents/MacOS/RexQuota"
cp packaging/Info.plist "$app/Contents/Info.plist"
cp Sources/RexQuota/Resources/antigravity-logo.png "$app/Contents/Resources/antigravity-logo.png"
cp Sources/RexQuota/Resources/grok-bot-icon.png "$app/Contents/Resources/grok-bot-icon.png"
cp scripts/install.sh "$app/Contents/Resources/install.sh"

codesign --force --options runtime --timestamp --sign "$identity" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

upload_zip="$stage/AI-Quota-Monitor-v$version-macos-universal.zip"
ditto -c -k --keepParent "$app" "$upload_zip"
xcrun notarytool submit "$upload_zip" --keychain-profile "$profile" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute -vv "$app"

final_zip="$task_root/artifacts/AI-Quota-Monitor-v$version-macos-universal.zip"
rm -f "$final_zip"
ditto -c -k --keepParent "$app" "$final_zip"
echo "notarized: $app"
echo "zip:       $final_zip"
shasum -a 256 "$final_zip"
stat -f '%z bytes' "$final_zip"
