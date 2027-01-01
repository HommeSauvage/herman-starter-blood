#!/usr/bin/env bash
# Seed demo data: target/app seed (builds fast if missing). Idempotent.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/seed.sh [--db PATH] [--build]

Apply migrations and run app.db.seed() (idempotent; calls every module's
seed in registry order) against DATABASE_PATH (or --db PATH, default
data/app.db). Reads .env when present. A missing target/app is built with
--opt 0 first; --build forces a fast rebuild. Prints "seeded records: N".
EOF
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
esac

exec "${SCRIPT_DIR}/run.sh" seed "$@"
