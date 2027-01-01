#!/usr/bin/env bash
# Local verification gate: typecheck, native tests, then a fast build.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/check.sh

Runs, in order:
  blood check --all-errors
  blood test --engine native
  blood build app.main -o target/app --opt 0
EOF
}

case "${1:-}" in
    '') ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
esac

require_blood
cd "$ROOT"
mkdir -p "${ROOT}/target"

log "blood check --all-errors"
"$BLOOD_BIN" check --all-errors
log "blood test --engine native"
"$BLOOD_BIN" test --engine native
log "blood build app.main -o target/app --opt 0"
"$BLOOD_BIN" build app.main -o target/app --opt 0
log "checks passed"
