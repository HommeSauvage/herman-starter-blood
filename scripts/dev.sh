#!/usr/bin/env bash
# Local dev runner: serve target/app on HOST/PORT defaults, building if missing.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/dev.sh [--build] [--port N] [--host H] [--db PATH] [-- app args...]

Serve the starter from target/app on HOST (default 127.0.0.1) and PORT
(default 8080). target/app is built with --opt 0 when missing; pass --build
to rebuild it first. A local .env file is read when present; PORT/HOST flags
override it. See scripts/run.sh --help for all options.
EOF
}

for arg in "$@"; do
    case "$arg" in
        -h|--help) usage; exit 0 ;;
    esac
done

exec "${SCRIPT_DIR}/run.sh" serve "$@"
