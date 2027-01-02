#!/usr/bin/env bash
# Local verification gate: typecheck, native tests, then a fast build.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/check.sh [--lint]

Runs, in order:
  blood check --all-errors
  blood lint        (only with --lint; exits 1 on any warning, so it is not
                     part of the default gate until lint findings are cleared)
  blood test --engine native
  blood build app.main -o target/app --opt 0
EOF
}

run_lint=0
while [ $# -gt 0 ]; do
    case "$1" in
        --lint) run_lint=1 ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
    shift
done

require_blood
cd "$ROOT"
mkdir -p "${ROOT}/target"

log "blood check --all-errors"
"$BLOOD_BIN" check --all-errors
if [ "$run_lint" = "1" ]; then
    log "blood lint"
    "$BLOOD_BIN" lint
fi
log "blood test --engine native"
"$BLOOD_BIN" test --engine native
log "blood build app.main -o target/app --opt 0"
"$BLOOD_BIN" build app.main -o target/app --opt 0
log "checks passed"
