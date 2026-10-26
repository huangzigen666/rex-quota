#!/bin/zsh
set -eu
task_root="${0:A:h:h}"
cd "$task_root"
swift build -c release --product RexQuota --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native
version="$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)"
task_bundle="$task_root/artifacts/余量-v$version.app"
mkdir -p "$task_bundle/Contents/MacOS" "$task_bundle/Contents/Resources"
cp .build/release/RexQuota "$task_bundle/Contents/MacOS/RexQuota"
cp packaging/Info.plist "$task_bundle/Contents/Info.plist"
zsh "$task_root/scripts/build-icons.sh"
cp "$task_root/artifacts/icons/AppIcon.icns" "$task_bundle/Contents/Resources/AppIcon.icns"
cp Sources/RexQuota/Resources/antigravity-logo.png "$task_bundle/Contents/Resources/antigravity-logo.png"
cp Sources/RexQuota/Resources/grok-bot-icon.png "$task_bundle/Contents/Resources/grok-bot-icon.png"
cp scripts/install.sh "$task_bundle/Contents/Resources/install.sh"
identity="$(zsh "$task_root/scripts/signing-identity.sh")"
if [[ -n "$identity" ]]; then
  codesign --force --sign "$identity" "$task_bundle"
  echo "signed with stable identity: $identity"
else
  codesign --force --sign - "$task_bundle"
  echo "signed ad-hoc: no stable code-signing identity found; a saved keychain key will need a re-import after the next rebuild"
fi
printf '%s\n' "$task_bundle"
