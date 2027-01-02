#!/usr/bin/env bash
# Run the compiled app: serve (default), migrate, or seed.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/run.sh [serve|migrate|seed] [options] [-- app args...]

Run the compiled starter at target/app. When target/app is missing, a fast
build (--opt 0) is made first; --build forces a fast rebuild.

Building takes the starter's per-checkout compiler lock; if another check or
build is compiling, this waits (BLOOD_COMPILER_LOCK_TIMEOUT, default 900s).

Modes:
  serve     Start the HTTP server (default)
  migrate   Apply database migrations, then exit
  seed      Apply migrations and seed demo data, then exit

Options:
  --port N     Port for serve (default: PORT or 8080)
  --host H     Bind address for serve (default: HOST or 127.0.0.1)
  --db PATH    SQLite database path (default: DATABASE_PATH or data/app.db)
  --build      Rebuild target/app with --opt 0 before running
  -h, --help   Show this help

Environment:
  APP_ENV, APP_NAME, APP_URL, PORT, HOST, DATABASE_PATH, APP_ROOT,
  TRUST_FORWARDED_HOST, DEMO_EMAIL, DEMO_PASSWORD. A local .env file is read
  when present; variables already set in the environment take precedence.
EOF
}

# Load .env before parsing flags so CLI flags override both .env and env.
load_env_file

mode=""
build_first=0
port_set=0
host_set=0
extra=()

while [ $# -gt 0 ]; do
    case "$1" in
        serve|migrate|seed)
            [ -z "$mode" ] || die "unexpected argument: $1 (mode already set to ${mode})"
            mode="$1"
            shift
            ;;
        --port)
            [ $# -ge 2 ] || die "--port requires a value"
            PORT="$2"
            port_set=1
            shift 2
            ;;
        --host)
            [ $# -ge 2 ] || die "--host requires a value"
            HOST="$2"
            host_set=1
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

[ -n "$mode" ] || mode="serve"

if [ "$mode" != "serve" ]; then
    [ "$port_set" = "0" ] || die "--port only applies to serve"
    [ "$host_set" = "0" ] || die "--host only applies to serve"
fi

if [ "$mode" = "serve" ]; then
    : "${HOST:=127.0.0.1}"
    : "${PORT:=8080}"
    case "$PORT" in
        ''|*[!0-9]*) die "PORT must be an integer between 1 and 65535 (got: ${PORT})" ;;
    esac
    if [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
        die "PORT must be an integer between 1 and 65535 (got: ${PORT})"
    fi
fi

: "${APP_ENV:=local}"
: "${DATABASE_PATH:=data/app.db}"
: "${APP_ROOT:=${ROOT}}"
export APP_ENV DATABASE_PATH APP_ROOT
if [ "$mode" = "serve" ]; then
    export HOST PORT
fi

cd "$ROOT"
ensure_db_parent "$DATABASE_PATH"

if [ "$build_first" = "1" ]; then
    build_app fast
else
    ensure_app_binary
fi

if [ "$mode" = "serve" ]; then
    log "serving target/app on ${HOST}:${PORT} (APP_ENV=${APP_ENV}, DATABASE_PATH=${DATABASE_PATH})"
else
    log "running target/app ${mode} (APP_ENV=${APP_ENV}, DATABASE_PATH=${DATABASE_PATH})"
fi

set -- "$mode"
if [ "$mode" = "serve" ]; then
    set -- "$@" --port "$PORT"
fi
set -- "$@" --db "$DATABASE_PATH"
if [ "${#extra[@]}" -gt 0 ]; then
    set -- "$@" "${extra[@]}"
fi
exec "${ROOT}/target/app" "$@"
