#!/usr/bin/env bash
# Apply database migrations: target/app migrate (builds fast if missing).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/migrate.sh [--db PATH] [--build]

Apply pending database migrations to DATABASE_PATH (or --db PATH, default
data/app.db). Reads .env when present. A missing target/app is built with
--opt 0 first; --build forces a fast rebuild. Prints "migrations applied".
EOF
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
esac

exec "${SCRIPT_DIR}/run.sh" migrate "$@"
