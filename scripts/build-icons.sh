#!/bin/zsh
# Generate every standard macOS icon representation from the approved master.
set -eu
task_root="${0:A:h:h}"
task_output="${1:-$task_root/artifacts/icons}"
task_source="$task_root/packaging/AppIcon.png"
task_iconset="$task_output/AppIcon.iconset"
mkdir -p "$task_iconset"
for task_size in 16 32 128 256 512; do
  sips -z "$task_size" "$task_size" "$task_source" --out "$task_iconset/icon_${task_size}x${task_size}.png" >/dev/null
  task_retina=$((task_size * 2))
  sips -z "$task_retina" "$task_retina" "$task_source" --out "$task_iconset/icon_${task_size}x${task_size}@2x.png" >/dev/null
done
iconutil -c icns "$task_iconset" -o "$task_output/AppIcon.icns"
printf '%s\n' "$task_output/AppIcon.icns"
