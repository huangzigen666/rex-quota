#!/bin/bash
# Public macOS App installer. Keep the release pin in sync when shipping a version.
# All effects live inside main: a truncated download cannot run a partial installer.
set -euo pipefail

main() {
  local version="0.4.7"
  local sha256="d4142ae93e4bcf5e82521693fd929a2d3ee59a77f45ae88b6a04ed0354776bf4"
  local url="https://www.huanghao.ink/downloads/RexQuota-v${version}-macos-universal.zip"
  local bundle_id="local.rex.quota.preview"
  local install_dir="${HOME}/Applications"
  local work_dir="" stage_dir="" destination="" lock_dir="" backup_moved=0 installed=0

  fail() { printf '安装失败：%s\n' "$*" >&2; exit 1; }
  cleanup() {
    local result=$?
    trap - EXIT
    if [[ "$backup_moved" == 1 && "$installed" == 0 && -d "$stage_dir/previous.app" ]]; then
      if [[ -e "$destination" || -L "$destination" ]] || ! mv "$stage_dir/previous.app" "$destination"; then
        printf '旧版保留在 %s/previous.app，请手动恢复。\n' "$stage_dir" >&2
        stage_dir=""
      fi
    fi
    [[ -z "$stage_dir" ]] || rm -rf "$stage_dir"
    [[ -z "$work_dir" ]] || rm -rf "$work_dir"
    [[ -z "$lock_dir" ]] || rmdir "$lock_dir"
    exit "$result"
  }

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dir)
        [[ $# -ge 2 && -n "$2" ]] || fail "--dir 后需要安装目录。"
        install_dir="$2"; shift 2 ;;
      --version) printf '%s\n' "$version"; return ;;
      --help|-h)
        printf '余量 macOS App 安装器\n用法：bash install.sh [--dir /绝对路径]\n默认：~/Applications/余量.app\n'
        return ;;
      *) fail "未知选项：$1（使用 --help 查看用法）。" ;;
    esac
  done

  [[ "$(uname -s)" == Darwin ]] || fail "当前安装器仅支持 macOS 14 及以上。"
  local os_version
  os_version="$(sw_vers -productVersion)"
  [[ "${os_version%%.*}" -ge 14 ]] || fail "需要 macOS 14 及以上，当前为 $os_version。"
  case "$(uname -m)" in arm64|x86_64) ;; *) fail "不支持当前处理器架构。" ;; esac
  [[ "$install_dir" == /* ]] || fail "--dir 必须使用绝对路径。"
  destination="${install_dir%/}/余量.app"
  [[ ! -L "$destination" ]] || fail "目标 App 是软链接，请选择实际安装目录。"
  if [[ -e "$destination" ]]; then
    [[ -d "$destination" ]] || fail "目标路径已被其他文件占用：$destination"
    local previous_id
    previous_id="$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null)" || fail "目标目录不是有效的余量 App。"
    [[ "$previous_id" == "$bundle_id" ]] || fail "目标目录属于其他应用，不会覆盖。"
  fi

  ensure_not_running() {
    local process_status=0
    pgrep -x RexQuota >/dev/null 2>&1 || process_status=$?
    [[ "$process_status" == 1 ]] || {
      [[ "$process_status" == 0 ]] && fail "余量仍在运行，请先退出后重新执行安装命令。"
      fail "无法确认余量是否在运行，请检查进程访问权限。"
    }
  }
  ensure_not_running

  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  work_dir="$(mktemp -d "${TMPDIR:-/tmp}/rexquota-download.XXXXXX")"
  local archive="$work_dir/release.zip"
  printf '正在下载余量 v%s…\n' "$version"
  curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
    --connect-timeout 15 --max-time 120 --retry 2 --output "$archive" "$url"
  printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 -c - >/dev/null || fail "下载包 SHA-256 不匹配，未修改已有安装。"
  ditto -x -k "$archive" "$work_dir/unpacked"
  local candidate="$work_dir/unpacked/余量.app"
  [[ -d "$candidate" && ! -L "$candidate" ]] || fail "发布包缺少余量.app。"
  [[ "$(plutil -extract CFBundleIdentifier raw "$candidate/Contents/Info.plist")" == "$bundle_id" ]] || fail "应用标识不匹配。"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$candidate/Contents/Info.plist")" == "$version" ]] || fail "应用版本不匹配。"
  [[ -x "$candidate/Contents/MacOS/RexQuota" ]] || fail "应用可执行文件缺失。"
  codesign --verify --deep --strict "$candidate" || fail "应用签名校验未通过，未修改已有安装。"

  mkdir -p "$install_dir"
  [[ -w "$install_dir" ]] || fail "安装目录不可写：$install_dir（默认用户目录无需 sudo）。"
  if mkdir "${install_dir%/}/.rexquota-install.lock" 2>/dev/null; then
    lock_dir="${install_dir%/}/.rexquota-install.lock"
  else
    fail "另一个安装过程正在使用此目录；若之前的安装被强制终止，请先检查 .rexquota-install.lock。"
  fi
  ensure_not_running
  stage_dir="$(mktemp -d "${install_dir%/}/.rexquota-install.XXXXXX")"
  ditto "$candidate" "$stage_dir/余量.app"
  codesign --verify --deep --strict "$stage_dir/余量.app" || fail "暂存应用签名校验未通过。"
  # Move within the destination filesystem; restore the old app if replacement fails.
  if [[ -e "$destination" ]]; then
    backup_moved=1
    mv "$destination" "$stage_dir/previous.app"
  fi
  mv "$stage_dir/余量.app" "$destination"
  installed=1
  printf '已安装余量 v%s：%s\n' "$version" "$destination"
  printf '打开方式：open "%s"\n' "$destination"
  printf '当前版本未做 Apple 公证；若系统拦截，请在 Finder 中右键 App →「打开」。\n'
  exit 0
}

main "$@"
