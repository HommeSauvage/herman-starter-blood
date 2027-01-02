#!/usr/bin/env bash
# Local setup: ensure Blood 0.0.30 and a C compiler, then fetch locked deps.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/setup.sh

One-time local setup:
  1. Reuse or install Blood 0.0.30 (scripts/toolchain.sh install)
  2. Verify clang (and lld on Linux) with scripts/toolchain.sh check
  3. Fetch package.lock dependencies into BLOOD_PKG_CACHE

Next: scripts/build.sh for a release build, scripts/dev.sh to serve locally,
or scripts/check.sh for check + native tests + fast build.
EOF
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    '') ;;
    *) die "unknown argument: $1" ;;
esac

"${SCRIPT_DIR}/toolchain.sh" install
"${SCRIPT_DIR}/toolchain.sh" check
require_blood
cd "$ROOT"
log "fetching locked dependencies (package.lock)"
# `blood pkg fetch` only populates BLOOD_PKG_CACHE (network/cache work, no
# compiler run), so it does not take the compiler lock.
"$BLOOD_BIN" pkg fetch
log "setup complete: scripts/build.sh (release), scripts/dev.sh (serve), scripts/check.sh (checks)"
