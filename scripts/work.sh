#!/usr/bin/env bash
# Run one pass of background work by hand: target/app work --limit N (builds if missing).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/work.sh [--limit N] [--db PATH] [--build] [-- app args...]

Run one pass of background work by hand. You rarely need this: the running
server has its own worker. Migrations first (idempotent), then at most N due
emails and N due jobs. With
MAIL_TRANSPORT=log (the local default) full emails print to stderr; in
production MAIL_TRANSPORT=resend with RESEND_API_KEY delivers over HTTPS.
Exits 0 when nothing is due or mail is disabled; failed deliveries are
recorded in mail_outbox.last_error and retried with 1m/5m/15m/1h backoff.

Options:
  --limit N    Maximum due emails, and jobs, to process (default: 20)
  --db PATH    SQLite database path (default: DATABASE_PATH or data/app.db)
  --build      Rebuild target/app with --opt 0 before running
  -h, --help   Show this help

Environment: APP_ENV, APP_URL, DATABASE_PATH, APP_ROOT,
MAIL_TRANSPORT, MAIL_FROM, MAIL_FROM_NAME, RESEND_API_KEY. A local .env file
is read when present; variables already set in the environment take precedence.
EOF
}

# Load .env before parsing flags so CLI flags override both .env and env.
load_env_file

limit="20"
build_first=0
extra=()

while [ $# -gt 0 ]; do
    case "$1" in
        --limit)
            [ $# -ge 2 ] || die "--limit requires a value"
            limit="$2"
            shift 2
            ;;
        --db)
            [ $# -ge 2 ] || die "--db requires a value"
            DATABASE_PATH="$2"
            shift 2
            ;;
        --build)
            build_first=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            while [ $# -gt 0 ]; do
                extra+=("$1")
                shift
            done
            ;;
        *)
            die "unknown option: $1 (use -- to pass arguments through to target/app)"
            ;;
    esac
done

case "$limit" in
    ''|*[!0-9]*) die "limit must be a non-negative integer (got: ${limit})" ;;
esac

: "${APP_ENV:=local}"
: "${DATABASE_PATH:=data/app.db}"
: "${APP_ROOT:=${ROOT}}"
export APP_ENV DATABASE_PATH APP_ROOT

cd "$ROOT"
ensure_db_parent "$DATABASE_PATH"

if [ "$build_first" = "1" ]; then
    build_app fast
else
    ensure_app_binary
fi

log "running target/app work --limit ${limit} (APP_ENV=${APP_ENV}, DATABASE_PATH=${DATABASE_PATH})"

set -- work --limit "$limit" --db "$DATABASE_PATH"
if [ "${#extra[@]}" -gt 0 ]; then
    set -- "$@" "${extra[@]}"
fi
exec "${ROOT}/target/app" "$@"
