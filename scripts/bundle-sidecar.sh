#!/bin/zsh
# Bundle the frozen read-only clhub sidecar into a macOS .app bundle with strict
# SHA-256 verification, forbidden-file guards, and isolated --self-check.
set -euo pipefail

task_root="${0:A:h:h}"
target=""
lock_file="$task_root/packaging/sidecar.lock.json"

fail() {
  printf 'bundle-sidecar.sh 错误：%s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
用法：zsh scripts/bundle-sidecar.sh <目标 app bundle 路径> [--lock <sidecar.lock.json>]

环境变量：
  REX_QUOTA_SIDECAR_TARBALL  显式指定本地 clhub-sidecar-v*.tar.gz 路径（仍强制校验 SHA-256）
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --lock)
      [[ $# -ge 2 && -n "$2" ]] || fail "--lock 需要文件路径。"
      lock_file="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      fail "未知选项：$1"
      ;;
    *)
      [[ -z "$target" ]] || fail "多余的位置参数：$1"
      target="$1"
      shift
      ;;
  esac
done

[[ -n "$target" ]] || { usage >&2; exit 2; }
[[ -d "$target/Contents/Resources" ]] || fail "目标不是有效的 app bundle：$target"
[[ -f "$lock_file" ]] || fail "未找到 sidecar 锁文件：$lock_file"

# Parse lockfile fields via stdlib python3 (zero external deps).
eval "$(/usr/bin/python3 - "$lock_file" <<'PY'
import json, shlex, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
for key in ('sidecar_version', 'artifact', 'sha256', 'min_schema_version'):
    if key not in data or data[key] in (None, ''):
        raise SystemExit(f'Missing required key in sidecar.lock.json: {key}')
ver = str(data['sidecar_version'])
art = str(data['artifact'])
url = str(data.get('url') or '').strip()
if not url:
    repo = str(data.get('repo') or '').strip()
    if not repo:
        raise SystemExit('sidecar.lock.json requires either "url" or "repo"')
    url = f"https://github.com/{repo}/releases/download/v{ver}/{art}"
print(f"sidecar_version={shlex.quote(ver)}")
print(f"artifact={shlex.quote(art)}")
print(f"expected_sha256={shlex.quote(str(data['sha256']).lower())}")
print(f"download_url={shlex.quote(url)}")
print(f"min_schema_version={shlex.quote(str(data['min_schema_version']))}")
PY
)"

cache_dir="$task_root/.cache/sidecar"
cache_tar="$cache_dir/$artifact"
sibling_tar="$task_root/../claude-provider-hub/dist/v${sidecar_version}/${artifact}"
tarball=""

if [[ -n "${REX_QUOTA_SIDECAR_TARBALL:-}" ]]; then
  [[ -f "$REX_QUOTA_SIDECAR_TARBALL" ]] || fail "REX_QUOTA_SIDECAR_TARBALL 不存在：$REX_QUOTA_SIDECAR_TARBALL"
  tarball="$REX_QUOTA_SIDECAR_TARBALL"
elif [[ -f "$cache_tar" ]]; then
  tarball="$cache_tar"
elif [[ -f "$sibling_tar" ]]; then
  tarball="$sibling_tar"
else
  mkdir -p "$cache_dir"
  tmp_dl="${cache_tar}.download.$$"
  trap 'rm -f "$tmp_dl"' EXIT
  printf '下载只读 sidecar：%s\n' "$download_url"
  /usr/bin/curl -fsSL "$download_url" -o "$tmp_dl" || fail "下载 sidecar 失败：$download_url"
  /bin/mv -f "$tmp_dl" "$cache_tar"
  trap - EXIT
  tarball="$cache_tar"
fi

actual_sha256="$(/usr/bin/shasum -a 256 "$tarball" | /usr/bin/awk '{print tolower($1)}')"
if [[ "$actual_sha256" != "$expected_sha256" ]]; then
  fail "SHA-256 校验失败（$tarball）：期望 $expected_sha256，实际 $actual_sha256"
fi

# Inspect tarball members before extraction: must include sidecar_server.py and exclude write/CLI modules.
/usr/bin/python3 - "$tarball" "$sidecar_version" <<'PY'
import pathlib, sys, tarfile
tar_path, version = sys.argv[1], sys.argv[2]
expected_top = f"clhub-sidecar-v{version}"
forbidden_names = {"bridge.py", "install.sh", "uninstall.sh", "upgrade.py", "clhub"}
found_entry = False
with tarfile.open(tar_path, "r:gz") as tf:
    for m in tf.getmembers():
        if not m.isfile():
            continue
        parts = pathlib.Path(m.name).parts
        if len(parts) < 2 or parts[0] != expected_top:
            raise SystemExit(f"Unexpected archive member root: {m.name}")
        if ".." in parts or "__pycache__" in parts or m.name.endswith(".pyc"):
            raise SystemExit(f"Forbidden path in sidecar archive: {m.name}")
        if parts[-1] in forbidden_names:
            raise SystemExit(f"Forbidden non-readonly file in sidecar archive: {m.name}")
        if parts[1:] == ("sidecar_server.py",):
            found_entry = True
if not found_entry:
    raise SystemExit("sidecar_server.py missing from sidecar archive")
PY

dest="$target/Contents/Resources/Sidecar"
stage_root="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/rexquota-sidecar-stage.XXXXXX")"
fake_home="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/rexquota-sidecar-home.XXXXXX")"
cleanup() {
  /bin/rm -rf "$stage_root" "$fake_home"
}
trap cleanup EXIT

/usr/bin/tar -xzf "$tarball" -C "$stage_root"
extracted_root="$stage_root/clhub-sidecar-v${sidecar_version}"
[[ -f "$extracted_root/sidecar_server.py" ]] || fail "解压后未找到 sidecar_server.py：$extracted_root"

# Strip any stray bytecode/metadata and install atomically into Contents/Resources/Sidecar.
/usr/bin/find "$extracted_root" \( -name '__pycache__' -o -name '*.pyc' -o -name '.DS_Store' \) -exec /bin/rm -rf {} + 2>/dev/null || true
/bin/chmod 755 "$extracted_root/sidecar_server.py"
/bin/cp "$lock_file" "$extracted_root/sidecar.lock.json"

/bin/rm -rf "$dest"
/bin/mv "$extracted_root" "$dest"

# Offline isolated self-check with -B (no .pyc written into app bundle before codesign).
self_check_json="$(
  HOME="$fake_home" PYTHONDONTWRITEBYTECODE=1 \
    /usr/bin/python3 -B "$dest/sidecar_server.py" --self-check
)" || fail "内置 sidecar --self-check 执行失败。"

/usr/bin/python3 - "$self_check_json" "$sidecar_version" "$min_schema_version" <<'PY'
import json, sys
payload = json.loads(sys.argv[1])
expected_ver = sys.argv[2]
min_schema = int(sys.argv[3])
if payload.get("status") != "ok":
    raise SystemExit(f"Unexpected self-check status: {payload!r}")
if payload.get("mode") != "readonly_sidecar":
    raise SystemExit(f"Unexpected sidecar mode: {payload!r}")
if payload.get("version") != expected_ver:
    raise SystemExit(f"Sidecar version mismatch: {payload.get('version')} != {expected_ver}")
if int(payload.get("schema_version", 0)) < min_schema:
    raise SystemExit(f"Schema version too low: {payload.get('schema_version')} < {min_schema}")
PY

printf '只读 sidecar v%s 已写入并自检通过：%s\n' "$sidecar_version" "$dest"
