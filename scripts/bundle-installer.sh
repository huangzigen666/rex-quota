#!/bin/bash
# Copy the installer into an app bundle as the bundled copy.
#
# The bundled copy cannot verify a hash of the ZIP that contains it, so it declares
# `bundled_mode=1`. That one injected line is the only difference from the canonical
# `scripts/install.sh`: nothing rewrites the pinned sha256, so the source of truth
# stays byte-identical to the published installer.
set -euo pipefail

# Resolve before any subshell: zsh replaces $0 inside $(...) with "zsh".
script_dir="$(cd "$(/usr/bin/dirname "$0")" && pwd)"

main() {
  local target="${1:-}"
  local source="$script_dir/install.sh"
  local anchor='  local bundled_mode=0'
  local line='  local bundled_mode=1                       # set by scripts/bundle-installer.sh'
  [[ -n "$target" ]] || { printf '用法：bundle-installer.sh <目标 app bundle 路径>\n' >&2; exit 1; }
  [[ -d "$target/Contents/Resources" ]] || { printf '目标不是 app bundle：%s\n' "$target" >&2; exit 1; }

  local count
  count="$(/usr/bin/grep -cF "$anchor" "$source")" || true
  [[ "$count" == 1 ]] || { printf 'install.sh 中锚点出现 %s 次，应为 1 次。\n' "$count" >&2; exit 1; }
  [[ "$(/usr/bin/grep -cF "$line" "$source")" == 0 ]] || { printf 'install.sh 已包含 bundled_mode 声明。\n' >&2; exit 1; }

  local destination="$target/Contents/Resources/install.sh"
  local temp="$destination.tmp-$$"
  /usr/bin/awk -v anchor="$anchor" -v line="$line" '
    $0 == anchor { print line; next }
    { print }
  ' "$source" > "$temp"
  /bin/chmod 755 "$temp"
  [[ -s "$temp" ]] || { printf '写入结果为空，放弃替换。\n' >&2; /bin/rm -f "$temp"; exit 1; }
  /bin/bash -n "$temp" || { printf '包内安装器语法校验失败，放弃替换。\n' >&2; /bin/rm -f "$temp"; exit 1; }
  /bin/mv -f "$temp" "$destination"
  printf '包内安装器已写入：%s\n' "$destination"
}

main "$@"
