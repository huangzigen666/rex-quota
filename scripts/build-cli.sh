#!/bin/zsh
# Build standalone CLI binaries (macOS / Windows / Linux) with Bun cross-compile.
# Node is not required on the target machine for these artifacts.
set -eu
task_root="${0:A:h:h}"
cd "$task_root"
command -v bun >/dev/null || { echo "bun is required (https://bun.sh)"; exit 2; }
out="$task_root/dist/cli"
mkdir -p "$out"
for target in bun-darwin-arm64 bun-darwin-x64 bun-windows-x64 bun-linux-x64; do
  file="$out/quota-$target"
  if [[ "$target" == bun-windows-* ]]; then file="$file.exe"; fi
  echo "building $target"
  bun build --compile --target="$target" scripts/quota-cli.mjs --outfile "$file"
  file "$file" | head -1
  shasum -a 256 "$file"
done
