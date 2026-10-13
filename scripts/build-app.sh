#!/bin/zsh
set -eu
task_root="${0:A:h:h}"
cd "$task_root"
swift build -c release --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native
task_bundle="$task_root/artifacts/余量.app"
mkdir -p "$task_bundle/Contents/MacOS" "$task_bundle/Contents/Resources"
cp .build/release/RexQuota "$task_bundle/Contents/MacOS/RexQuota"
cp packaging/Info.plist "$task_bundle/Contents/Info.plist"
codesign --force --sign - "$task_bundle"
printf '%s\n' "$task_bundle"
