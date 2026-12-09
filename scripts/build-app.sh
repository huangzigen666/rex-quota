#!/bin/zsh
set -euo pipefail

task_root="${0:A:h:h}"
scratch_path="${REX_QUOTA_SCRATCH_PATH:-/tmp/rex-quota-release}"
clean_scratch=0
do_install=0
install_dir="/Applications"
launch_after_install=1

usage() {
  cat <<'EOF'
用法：zsh scripts/build-app.sh [选项]

选项：
  --scratch-path <dir>  指定 SwiftPM scratch 目录（默认：/tmp/rex-quota-release）
  --clean               构建前清空 scratch 目录（结构体布局变更时可避免增量 ABI 问题）
  --install             构建并签名后替换安装到 /Applications/余量 AI Quota Monitor.app 并启动
  --install-dir <dir>   配合 --install 使用，指定安装目录（默认：/Applications）
  --no-launch           配合 --install 使用，仅替换安装不自动启动
  -h, --help            显示此帮助信息
EOF
}

fail() {
  printf 'build-app.sh 错误：%s\n' "$*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --scratch-path)
      [[ $# -ge 2 && -n "$2" ]] || fail "--scratch-path 需要目录路径。"
      scratch_path="$2"
      shift 2
      ;;
    --clean)
      clean_scratch=1
      shift
      ;;
    --install)
      do_install=1
      shift
      ;;
    --install-dir)
      [[ $# -ge 2 && -n "$2" ]] || fail "--install-dir 需要绝对目录路径。"
      install_dir="$2"
      shift 2
      ;;
    --no-launch)
      launch_after_install=0
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'build-app.sh 未知选项：%s（使用 --help 查看用法）\n' "$1" >&2
      exit 2
      ;;
  esac
done

if [[ "$do_install" == 1 && "$install_dir" != /* ]]; then
  fail "--install-dir 必须使用绝对路径：$install_dir"
fi

cd "$task_root"

if [[ "$clean_scratch" == 1 && -d "$scratch_path" ]]; then
  rm -rf "$scratch_path"
fi

swift build -c release \
  --product RexQuota \
  --scratch-path "$scratch_path" \
  --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  --build-system native

version="$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)"
app_name="$(plutil -extract CFBundleName raw packaging/Info.plist)"
bundle_id="$(plutil -extract CFBundleIdentifier raw packaging/Info.plist)"
task_bundle="$task_root/artifacts/余量-v$version.app"

rm -rf "$task_bundle"
mkdir -p "$task_bundle/Contents/MacOS" "$task_bundle/Contents/Resources"
cp "$scratch_path/release/RexQuota" "$task_bundle/Contents/MacOS/RexQuota"
cp packaging/Info.plist "$task_bundle/Contents/Info.plist"
zsh "$task_root/scripts/build-icons.sh"
cp "$task_root/artifacts/icons/AppIcon.icns" "$task_bundle/Contents/Resources/AppIcon.icns"
cp Sources/RexQuota/Resources/*.png "$task_bundle/Contents/Resources/"
zsh "$task_root/scripts/bundle-installer.sh" "$task_bundle"
zsh "$task_root/scripts/bundle-sidecar.sh" "$task_bundle"

identity="$(zsh "$task_root/scripts/signing-identity.sh")"
if [[ -n "$identity" ]]; then
  codesign --force --sign "$identity" "$task_bundle"
  echo "signed with stable identity: $identity"
else
  codesign --force --sign - "$task_bundle"
  echo "signed ad-hoc: no stable code-signing identity found; a saved keychain key will need a re-import after the next rebuild"
fi
codesign --verify --deep --strict "$task_bundle"
printf '%s\n' "$task_bundle"

if [[ "$do_install" == 1 ]]; then
  install_dest="${install_dir%/}/${app_name}.app"
  [[ -d "$install_dir" ]] || mkdir -p "$install_dir"
  [[ -w "$install_dir" ]] || fail "安装目录不可写：$install_dir"
  [[ ! -L "$install_dest" ]] || fail "目标路径是软链接，拒绝覆盖：$install_dest"
  if [[ -e "$install_dest" ]]; then
    [[ -d "$install_dest" ]] || fail "目标路径已被普通文件占用：$install_dest"
    existing_id="$(plutil -extract CFBundleIdentifier raw "$install_dest/Contents/Info.plist" 2>/dev/null || true)"
    [[ "$existing_id" == "$bundle_id" ]] || fail "目标目录不属于 ${bundle_id}，拒绝覆盖：$install_dest"
  fi

  if pgrep -x RexQuota >/dev/null 2>&1; then
    pkill -x RexQuota 2>/dev/null || true
    waited=0
    while pgrep -x RexQuota >/dev/null 2>&1; do
      (( waited++ < 50 )) || fail "等待运行中的 RexQuota 退出超时，请手动退出后重试。"
      sleep 0.1
    done
  fi

  stage_dir="$(mktemp -d "${install_dir%/}/.rexquota-dev-install.XXXXXX")"
  backup_moved=0
  installed=0
  cleanup_install() {
    local rc=$?
    if [[ "$backup_moved" == 1 && "$installed" == 0 && -d "$stage_dir/previous.app" && ! -e "$install_dest" ]]; then
      mv "$stage_dir/previous.app" "$install_dest" || true
    fi
    rm -rf "$stage_dir"
    return "$rc"
  }
  trap cleanup_install EXIT

  ditto "$task_bundle" "$stage_dir/${app_name}.app"
  codesign --verify --deep --strict "$stage_dir/${app_name}.app"
  if [[ -e "$install_dest" ]]; then
    mv "$install_dest" "$stage_dir/previous.app"
    backup_moved=1
  fi
  mv "$stage_dir/${app_name}.app" "$install_dest"
  installed=1
  echo "installed: $install_dest"

  if [[ "$launch_after_install" == 1 ]]; then
    open "$install_dest"
    echo "launched: $install_dest"
  fi
fi
