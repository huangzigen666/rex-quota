#!/bin/zsh
# Print a stable code-signing identity name when this machine has one.
#
# The DeepSeek key is stored in the login keychain. A keychain item's ACL is
# bound to the code identity, and an ad-hoc signature changes its cdhash on
# every rebuild, so the saved key becomes unreadable after the next build.
# Prefer a stable certificate (Developer ID or Apple Development) for local
# artifacts; callers fall back to ad-hoc when nothing is printed.
#
# REXQUOTA_FORCE_ADHOC=1 keeps the old ad-hoc output (for a build machine
# without a usable identity or for a deliberately unsigned artifact).
set -eu
[[ "${REXQUOTA_FORCE_ADHOC:-0}" == "1" ]] && exit 0
identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
for pattern in "Developer ID Application" "Apple Development"; do
  name="$(printf '%s\n' "$identities" | awk -F'"' -v pattern="$pattern" 'index($0, pattern) { print $2; exit }')"
  if [[ -n "$name" ]]; then
    printf '%s\n' "$name"
    exit 0
  fi
done
exit 0
