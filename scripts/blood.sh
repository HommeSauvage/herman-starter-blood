#!/usr/bin/env bash
# Run the pinned Blood compiler under the starter's compiler lock.
# Usage: scripts/blood.sh [--no-lock] [--] <blood args...>
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/blood.sh [--no-lock] [--] <blood args...>

Run the starter's pinned Blood 0.0.30 compiler with the per-checkout compiler
lock held, so agents and terminals compile one at a time instead of exhausting
memory. The working directory is the starter root; paths such as tests/... and
app.main are relative to it.

Examples:
  scripts/blood.sh test --engine native tests/modules/notes/notes_tests.blood
  scripts/blood.sh test --engine native -k "notes"
  scripts/blood.sh check --all-errors
  scripts/blood.sh build app.main -o target/app --opt 0
  scripts/blood.sh lint

Typical inner loop: `scripts/blood.sh check --all-errors` plus a targeted or
pure test. Pure VM tests are light (tests/authz_tests.blood is ~0.7 GB / 1s);
the full native suite is the ~4 GB step, so save `scripts/check.sh` (check +
full native suite + fast build) for milestones. Every heavy command here takes
the starter's compiler lock and waits for other compilers.

Examples (inner loop and targeted runs):
  scripts/blood.sh check --all-errors
  scripts/blood.sh test --engine vm tests/authz_tests.blood
  scripts/blood.sh test --engine native -k "notes"
  scripts/blood.sh build app.main -o target/app --opt 0

Do not use this wrapper to serve an app: a `run` command holds the lock while
the program runs. Use scripts/dev.sh or scripts/run.sh, which build under the
lock and release it before exec'ing target/app.

Options:
  --no-lock   Do not take the compiler lock (for non-compiling commands such as
              `blood --version` or `blood guide`)
  -h, --help  Show this help; use `scripts/blood.sh -- --help` for blood's help
  --          Stop parsing wrapper options; pass the rest to blood

Environment:
  BLOOD_COMPILER_LOCK_TIMEOUT  Seconds to wait for the lock (default: 900;
                               0 fails immediately when another compiler is busy)
  BLOOD_COMPILER_LOCK_FILE     Shared lock path (default: target/.compiler.lock)

Uses the same toolchain resolution as scripts/check.sh and sets BLOOD_BIN,
BLOOD_TOOLCHAIN and BLOOD_PKG_CACHE for you; no manual env exports are needed.

Memory notes: do not lower BLOOD_JOBS or add --frozen to save memory. BLOOD_JOBS
does not reduce the compiler's peak RSS and makes tests slower; --frozen
bypasses the warm caches and behaves like a cold run.
EOF
}

no_lock=0
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --no-lock) no_lock=1; shift ;;
        --) shift; break ;;
        *) break ;;
    esac
done

if [ "$#" -lt 1 ]; then
    usage >&2
    exit 2
fi

require_blood
cd "$ROOT"

if [ "$no_lock" = "1" ]; then
    exec "$BLOOD_BIN" "$@"
fi

rc=0
with_compiler_lock "$BLOOD_BIN" "$@" || rc=$?
exit "$rc"
