#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FABER_BIN="${FABER_BIN:-$(command -v faber 2>/dev/null || echo /Applications/Faber.app/Contents/Helpers/faber)}"

if [ ! -x "$FABER_BIN" ]; then
  echo "faber CLI not found (expected /opt/homebrew/bin/faber or /Applications/Faber.app/Contents/Helpers/faber)" >&2
  exit 3
fi

MODE="--changed-only"
if [ "${1:-}" = "--all" ]; then
  MODE=""
fi

cd "$REPO_ROOT"
OUT_JSON="$("$FABER_BIN" audit --static $MODE --json || true)"
printf '%s\n' "$OUT_JSON" | python3 -c '
import sys, json, collections
raw = sys.stdin.read().strip()
if not raw:
    print("faber: empty output", file=sys.stderr)
    sys.exit(3)
d = json.loads(raw)
code = d.get("exitCode", 0)
results = d.get("results") or []
if not results and d.get("error"):
    print("faber error:", d["error"].get("message", d["error"]), file=sys.stderr)
    sys.exit(code or 2)
for r in results:
    fs = r.get("findings", [])
    sev = dict(collections.Counter(f.get("severity") for f in fs))
    top = collections.Counter(f.get("ruleId") for f in fs).most_common(5)
    plat = r.get("platform", "default")
    print(f"[faber:{plat}] total={len(fs)} sev={sev} top={top}")
sys.exit(code)
'
