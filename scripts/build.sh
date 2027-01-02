#!/usr/bin/env bash
# Compile the starter into target/app: release (default) or fast.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/build.sh [--release|--fast]

  --release  Production build (default):
             blood build app.main -o target/app --opt 3 --lto full
  --fast     Development build:
             blood build app.main -o target/app --opt 0

Uses the local toolchain from CONTRACT.txt when present, otherwise
HERMAN_BLOOD_HOME (blood 0.0.30), otherwise blood 0.0.30 on PATH.
Compiler runs take the starter's per-checkout compiler lock, so a build waits
while another check/build is compiling (BLOOD_COMPILER_LOCK_TIMEOUT, default 900s).
EOF
}

mode="release"
while [ $# -gt 0 ]; do
    case "$1" in
        --fast) mode="fast" ;;
        --release) mode="release" ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option: $1 (try --fast or --release)" ;;
    esac
    shift
done

build_app "$mode"
if [ "$mode" = "release" ]; then
    log "built target/app (release: --opt 3 --lto full)"
else
    log "built target/app (fast: --opt 0)"
fi
