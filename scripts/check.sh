#!/usr/bin/env bash
# Local verification gate: typecheck, native tests, then a fast build.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/check.sh [--quick] [--lint]

Runs, in order, under the starter's compiler lock (concurrent checks and
builds wait for each other instead of compiling at the same time):
  blood check --all-errors
  blood lint        (only with --lint; exits 1 on any warning, so it is not
                     part of the default gate until lint findings are cleared)
  blood test --engine native
  blood build app.main -o target/app --opt 0

--quick runs only `blood check --all-errors` plus the pure VM tests in
tests/authz_tests.blood, skipping the full native suite and the build. It is
for the inner loop; run the default gate before finishing a change.

For other targeted compiler runs (tests, build, lint, ...) use scripts/blood.sh:
  scripts/blood.sh test --engine native tests/modules/notes/notes_tests.blood
  scripts/blood.sh test --engine native -k "notes"
  scripts/blood.sh test --engine vm tests/authz_tests.blood

Wait timeout: BLOOD_COMPILER_LOCK_TIMEOUT seconds (default 900; 0 = fail
immediately when another compiler holds the lock). Set BLOOD_COMPILER_LOCK_FILE
to share one lock across copies (default: target/.compiler.lock).
EOF
}

run_lint=0
quick=0
while [ $# -gt 0 ]; do
    case "$1" in
        --lint) run_lint=1 ;;
        --quick) quick=1 ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
    shift
done

require_blood
cd "$ROOT"
mkdir -p "${ROOT}/target"

# One lock for the whole gate: check, tests and build run back to back, and
# another check/build waits for the whole sequence instead of interleaving.
lock_compiler

log "blood check --all-errors"
with_compiler_lock "$BLOOD_BIN" check --all-errors
if [ "$run_lint" = "1" ]; then
    log "blood lint"
    with_compiler_lock "$BLOOD_BIN" lint
fi
if [ "$quick" = "1" ]; then
    if [ -f "${ROOT}/tests/authz_tests.blood" ]; then
        log "blood test --engine vm tests/authz_tests.blood (quick)"
        with_compiler_lock "$BLOOD_BIN" test --engine vm tests/authz_tests.blood
    fi
    log "quick checks passed (run scripts/check.sh for the full native suite + build)"
else
    log "blood test --engine native"
    with_compiler_lock "$BLOOD_BIN" test --engine native
    # build_app keeps the build command in one place; the outer lock is held.
    build_app fast
    log "checks passed"
fi
