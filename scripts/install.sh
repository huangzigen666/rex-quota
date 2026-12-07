#!/bin/bash
# Public macOS App installer. Keep the release pin in sync when shipping a version.
# All effects live inside main: a truncated download cannot run a partial installer.
set -euo pipefail

main() {
  local version="0.5.13"
  local sha256="e17f02a662cd6a8cc135d3aae32f2b27b05a5ca13e02aed478bd7d2214389617"
  local url="https://www.huanghao.ink/downloads/AI-Quota-Monitor-v${version}-macos-universal.zip"
  local app_name="余量 AI Quota Monitor"
  local legacy_name="余量"
  local bundle_id="local.rex.quota.preview"
  local install_dir="${HOME}/Applications"
  local archive_override=""
  local sha256_override=""
  local bundled_version=""
  local expected_sha256="$sha256"
  local expected_version="$version"
  local version_override=""
  local wait_pid=""
  local relaunch=0
  local work_dir="" stage_dir="" destination="" legacy_destination="" lock_dir="" backup_moved=0 legacy_moved=0 installed=0

  fail() { printf '安装失败：%s\n' "$*" >&2; exit 1; }
  cleanup() {
    local result=$?
    local restore_failed=0
    trap - EXIT
    if [[ "$backup_moved" == 1 && "$installed" == 0 && -d "$stage_dir/previous.app" ]]; then
      if [[ -e "$destination" || -L "$destination" ]] || ! mv "$stage_dir/previous.app" "$destination"; then
        printf '旧版保留在 %s/previous.app，请手动恢复。\n' "$stage_dir" >&2
        restore_failed=1
      fi
    fi
    if [[ "$legacy_moved" == 1 && "$installed" == 0 && -d "$stage_dir/legacy.app" ]]; then
      if [[ -e "$legacy_destination" || -L "$legacy_destination" ]] || ! mv "$stage_dir/legacy.app" "$legacy_destination"; then
        printf '旧版保留在 %s/legacy.app，请手动恢复。\n' "$stage_dir" >&2
        restore_failed=1
      fi
    fi
    if [[ "$restore_failed" == 1 ]]; then stage_dir=""; fi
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
      --archive)
        [[ $# -ge 2 && -n "$2" ]] || fail "--archive 后需要本地更新包路径。"
        archive_override="$2"; shift 2 ;;
      --sha256)
        [[ $# -ge 2 && -n "$2" ]] || fail "--sha256 后需要哈希值。"
        expected_sha256="$2"; sha256_override="$2"; shift 2 ;;
      --expected-version)
        [[ $# -ge 2 && -n "$2" ]] || fail "--expected-version 后需要版本号。"
        expected_version="$2"; version_override="$2"; shift 2 ;;
      --wait-pid)
        [[ $# -ge 2 && -n "$2" ]] || fail "--wait-pid 后需要进程号。"
        wait_pid="$2"; shift 2 ;;
      --relaunch)
        relaunch=1; shift ;;
      --version) printf '%s\n' "${bundled_version:-$version}"; return ;;
      --help|-h)
        if [[ -n "$bundled_version" ]]; then
          printf '余量包内更新助手由应用调用。手动安装请将 App 拖到应用程序目录。\n'
        else
          printf '余量 AI Quota Monitor 安装器\n用法：bash install.sh [--dir /绝对路径]\n默认：~/Applications/余量 AI Quota Monitor.app\n'
        fi
        return ;;
      *) fail "未知选项：$1（使用 --help 查看用法）。" ;;
    esac
  done

  if [[ -n "$bundled_version" && ( -z "$archive_override" || -z "$version_override" ) ]]; then
    fail "包内更新助手需要 --archive、--sha256 和 --expected-version。手动安装请将 App 拖到应用程序目录。"
  fi
  if [[ -n "$archive_override" ]]; then
    [[ "$sha256_override" =~ ^[[:xdigit:]]{64}$ ]] || fail "本地归档必须指定有效的 --sha256。"
    [[ -n "$version_override" ]] || fail "本地归档必须指定 --expected-version。"
  fi

  [[ "$(uname -s)" == Darwin ]] || fail "当前安装器仅支持 macOS 14 及以上。"
  local os_version
  os_version="$(sw_vers -productVersion)"
  [[ "${os_version%%.*}" -ge 14 ]] || fail "需要 macOS 14 及以上，当前为 $os_version。"
  case "$(uname -m)" in arm64|x86_64) ;; *) fail "不支持当前处理器架构。" ;; esac
  [[ "$install_dir" == /* ]] || fail "--dir 必须使用绝对路径。"
  destination="${install_dir%/}/${app_name}.app"
  legacy_destination="${install_dir%/}/${legacy_name}.app"
  verify_destination() {
    [[ ! -L "$destination" ]] || fail "目标 App 是软链接，请选择实际安装目录。"
    if [[ -e "$destination" ]]; then
      [[ -d "$destination" ]] || fail "目标路径已被其他文件占用：$destination"
      local previous_id
      previous_id="$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null)" || fail "目标目录不是有效的余量 AI Quota Monitor App。"
      [[ "$previous_id" == "$bundle_id" ]] || fail "目标目录属于其他应用，不会覆盖。"
    fi
  }
  verify_destination
  if [[ -L "$legacy_destination" || ! -d "$legacy_destination" ]] ||
    [[ "$(plutil -extract CFBundleIdentifier raw "$legacy_destination/Contents/Info.plist" 2>/dev/null)" != "$bundle_id" ]]; then
    legacy_destination=""
  fi

  # Only a copy running from the destination we are about to replace is a problem:
  # replacing it in place would leave the process reading an unmounted binary.
  # A copy running from another directory is none of our business.
  ensure_not_running() {
    local running pid executable folder id target resolved
    local targets=()
    for target in "$destination" "$legacy_destination"; do
      [[ -n "$target" && -d "$target" ]] || continue
      resolved="$(cd -P -- "$target" && pwd -P)" || fail "无法确认安装目标路径。"
      targets+=("$resolved")
    done
    [[ ${#targets[@]} -gt 0 ]] || return 0
    running="$(pgrep -x RexQuota 2>/dev/null)" || {
      [[ "$?" == 1 ]] || fail "无法确认余量是否在运行，请检查进程访问权限。"
      return 0
    }
    for pid in $running; do
      executable="$(ps -ww -o comm= -p "$pid" 2>/dev/null)" || {
        if kill -0 "$pid" 2>/dev/null; then fail "无法确认运行中的余量路径。"; fi
        continue
      }
      [[ "$executable" == /* ]] || fail "无法确认运行中的余量路径。"
      # Walk to the bundle root after resolving directory aliases. Missing executable
      # directories can be reported for an unrelated process that has just exited.
      folder="${executable%/*}"
      if [[ "$folder" == */Contents/MacOS ]]; then folder="${folder%/Contents/MacOS}"; fi
      if ! resolved="$(cd -P -- "$folder" 2>/dev/null && pwd -P)"; then
        if kill -0 "$pid" 2>/dev/null; then fail "无法确认运行中的余量路径。"; fi
        continue
      fi
      for target in "${targets[@]}"; do
        case "$resolved" in
          "$target"|"$target"/*) fail "余量正在从 ${target} 运行，请先退出后重新执行安装命令。" ;;
        esac
      done
    done
  }
  if [[ -n "$wait_pid" ]]; then
    local waited=0
    while kill -0 "$wait_pid" 2>/dev/null; do
      local state
      state="$(ps -o stat= -p "$wait_pid" 2>/dev/null | tr -d ' ')"
      [[ -z "$state" || "$state" == Z* ]] && break
      (( waited++ < 120 )) || fail "等待 App 退出超时。"
      sleep 1
    done
  fi
  ensure_not_running

  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  work_dir="$(mktemp -d "${TMPDIR:-/tmp}/rexquota-download.XXXXXX")"
  local archive
  if [[ -n "$archive_override" ]]; then
    [[ -f "$archive_override" && ! -L "$archive_override" ]] || fail "本地更新包不存在或不是普通文件：$archive_override"
    archive="$work_dir/release.zip"
    /bin/cp "$archive_override" "$archive"
  else
    archive="$work_dir/release.zip"
    printf '正在下载余量 v%s…\n' "$version"
    curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
      --connect-timeout 15 --max-time 120 --retry 2 --output "$archive" "$url"
  fi
  printf '%s  %s\n' "$expected_sha256" "$archive" | shasum -a 256 -c - >/dev/null || fail "包 SHA-256 不匹配，未修改已有安装。"
  ditto -x -k "$archive" "$work_dir/unpacked"
  local candidate="$work_dir/unpacked/${app_name}.app"
  [[ -d "$candidate" && ! -L "$candidate" ]] || fail "发布包缺少${app_name}.app。"
  [[ "$(plutil -extract CFBundleIdentifier raw "$candidate/Contents/Info.plist")" == "$bundle_id" ]] || fail "应用标识不匹配。"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$candidate/Contents/Info.plist")" == "$expected_version" ]] || fail "应用版本不匹配。"
  [[ -x "$candidate/Contents/MacOS/RexQuota" ]] || fail "应用可执行文件缺失。"
  codesign --verify --deep --strict "$candidate" || fail "应用签名校验未通过，未修改已有安装。"
  local signature
  signature="$(codesign -dv "$candidate" 2>&1)" || fail "无法读取应用签名团队。"
  /usr/bin/grep -qx 'TeamIdentifier=MS5XU6JBSM' <<< "$signature" || fail "应用签名团队不匹配，未修改已有安装。"

  mkdir -p "$install_dir"
  [[ -w "$install_dir" ]] || fail "安装目录不可写：$install_dir（默认用户目录无需 sudo）。"
  if mkdir "${install_dir%/}/.rexquota-install.lock" 2>/dev/null; then
    lock_dir="${install_dir%/}/.rexquota-install.lock"
  else
    fail "另一个安装过程正在使用此目录；若之前的安装被强制终止，请先检查 .rexquota-install.lock。"
  fi
  stage_dir="$(mktemp -d "${install_dir%/}/.rexquota-install.XXXXXX")"
  ditto "$candidate" "$stage_dir/${app_name}.app"
  codesign --verify --deep --strict "$stage_dir/${app_name}.app" || fail "暂存应用签名校验未通过。"
  verify_destination
  if [[ -n "$legacy_destination" ]]; then
    [[ ! -L "$legacy_destination" && -d "$legacy_destination" &&
       "$(plutil -extract CFBundleIdentifier raw "$legacy_destination/Contents/Info.plist" 2>/dev/null)" == "$bundle_id" ]] ||
      fail "旧版 App 已发生变化，未修改已有安装。"
  fi
  ensure_not_running
  # Move within the destination filesystem; restore the old app if replacement fails.
  if [[ -e "$destination" ]]; then
    backup_moved=1
    mv "$destination" "$stage_dir/previous.app"
  fi
  if [[ -n "$legacy_destination" && -e "$legacy_destination" ]]; then
    legacy_moved=1
    mv "$legacy_destination" "$stage_dir/legacy.app"
  fi
  mv "$stage_dir/${app_name}.app" "$destination"
  installed=1
  printf '已安装余量 AI Quota Monitor v%s：%s\n' "$expected_version" "$destination"
  if [[ "$legacy_moved" == 1 ]]; then printf '已迁移旧版「%s.app」到新名称。\n' "$legacy_name"; fi
  if [[ "$relaunch" == 1 ]]; then
    open "$destination" >/dev/null 2>&1 || true
  fi
  printf '打开方式：open "%s"\n' "$destination"
  printf '当前版本未做 Apple 公证；若系统拦截，请在 Finder 中右键 App →「打开」。\n'
  exit 0
}

main "$@"
