#!/usr/bin/env bash
# Shared helpers for the Herman Blood starter scripts (bash 3.2 compatible).
# Source this file; do not execute it directly.

set -euo pipefail

COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${COMMON_DIR}/.." && pwd)"
BLOOD_VERSION="0.0.30"

# Local toolchain layout from CONTRACT.txt. Override the directories when the
# starter is checked out elsewhere, or when HERMAN_BLOOD_HOME is used.
CONTRACT_TOOLCHAIN_DIR="${HERMAN_BLOOD_TOOLCHAIN_DIR:-/Users/aladdin/Projects/clique-herman/scratchpad/assessment/toolchain}"
CONTRACT_PKG_CACHE="${HERMAN_BLOOD_PKG_CACHE:-/Users/aladdin/Projects/clique-herman/scratchpad/assessment/pkg-cache}"
HERMAN_BLOOD_HOME="${HERMAN_BLOOD_HOME:-${HOME}/.blood}"

case "${CONTRACT_TOOLCHAIN_DIR}" in /*) ;; *) CONTRACT_TOOLCHAIN_DIR="${PWD}/${CONTRACT_TOOLCHAIN_DIR}" ;; esac
case "${CONTRACT_PKG_CACHE}" in /*) ;; *) CONTRACT_PKG_CACHE="${PWD}/${CONTRACT_PKG_CACHE}" ;; esac
case "${HERMAN_BLOOD_HOME}" in /*) ;; *) HERMAN_BLOOD_HOME="${PWD}/${HERMAN_BLOOD_HOME}" ;; esac

log() { printf '[blood] %s\n' "$*" >&2; }
die() { printf '[blood] error: %s\n' "$*" >&2; exit 1; }

blood_version_line() {
    local bin="$1" output
    output="$("$bin" --version 2>/dev/null || true)"
    printf '%s\n' "${output%%$'\n'*}"
}

blood_version_matches() {
    local bin="$1" line
    line="$(blood_version_line "$bin")"
    [ "$line" = "blood ${BLOOD_VERSION}" ] || [[ "$line" == "blood ${BLOOD_VERSION} "* ]]
}

prepend_path() {
    local dir="$1"
    case ":${PATH}:" in
        *":${dir}:"*) ;;
        *) PATH="${dir}:${PATH}"; export PATH ;;
    esac
}

use_toolchain_dir() {
    local dir="$1"
    prepend_path "$dir"
    BLOOD_BIN="${dir}/blood"
    export BLOOD_BIN
    : "${BLOOD_TOOLCHAIN:=local}"
    export BLOOD_TOOLCHAIN
}

# Resolve BLOOD_BIN and the contract's Blood env vars. Resolution order:
#   BLOOD_BIN -> contract toolchain -> $HERMAN_BLOOD_HOME toolchains/v0.0.30
#   -> $HERMAN_BLOOD_HOME/bin -> blood on PATH. Only a 0.0.30 binary is
#   accepted between steps so a stale install never masks a valid one.
configure_toolchain_env() {
    # The contract's shared package cache is preferred whenever it exists so
    # every local Blood command reuses the same fetched dependency cache.
    if [ -d "$CONTRACT_PKG_CACHE" ]; then
        : "${BLOOD_PKG_CACHE:=${CONTRACT_PKG_CACHE}}"
        export BLOOD_PKG_CACHE
    fi

    if [ -n "${BLOOD_BIN:-}" ]; then
        case "${BLOOD_BIN}" in
            */*) case "${BLOOD_BIN}" in /*) ;; *) BLOOD_BIN="${PWD}/${BLOOD_BIN}" ;; esac ;;
        esac
        export BLOOD_BIN
        if [ -x "$BLOOD_BIN" ] && blood_version_matches "$BLOOD_BIN"; then
            : "${BLOOD_TOOLCHAIN:=local}"
            export BLOOD_TOOLCHAIN
        fi
        return 0
    fi

    if [ -x "${CONTRACT_TOOLCHAIN_DIR}/blood" ] && blood_version_matches "${CONTRACT_TOOLCHAIN_DIR}/blood"; then
        use_toolchain_dir "$CONTRACT_TOOLCHAIN_DIR"
        return 0
    fi

    if [ -x "${HERMAN_BLOOD_HOME}/toolchains/v${BLOOD_VERSION}/blood" ] && blood_version_matches "${HERMAN_BLOOD_HOME}/toolchains/v${BLOOD_VERSION}/blood"; then
        use_toolchain_dir "${HERMAN_BLOOD_HOME}/toolchains/v${BLOOD_VERSION}"
        return 0
    fi

    if [ -x "${HERMAN_BLOOD_HOME}/bin/blood" ] && blood_version_matches "${HERMAN_BLOOD_HOME}/bin/blood"; then
        use_toolchain_dir "${HERMAN_BLOOD_HOME}/bin"
        return 0
    fi

    if command -v blood >/dev/null 2>&1; then
        local path_blood
        path_blood="$(command -v blood)"
        if blood_version_matches "$path_blood"; then
            BLOOD_BIN="$path_blood"
            export BLOOD_BIN
            : "${BLOOD_TOOLCHAIN:=local}"
            export BLOOD_TOOLCHAIN
            return 0
        fi
    fi

    # No matching compiler. Expose whatever is present so require_blood can
    # report the version mismatch precisely.
    local candidate
    for candidate in \
        "${CONTRACT_TOOLCHAIN_DIR}/blood" \
        "${HERMAN_BLOOD_HOME}/toolchains/v${BLOOD_VERSION}/blood" \
        "${HERMAN_BLOOD_HOME}/bin/blood"; do
        if [ -x "$candidate" ]; then
            BLOOD_BIN="$candidate"
            export BLOOD_BIN
            return 0
        fi
    done
    if command -v blood >/dev/null 2>&1; then
        BLOOD_BIN="$(command -v blood)"
        export BLOOD_BIN
        return 0
    fi
    return 1
}

require_blood() {
    configure_toolchain_env || true
    if [ -z "${BLOOD_BIN:-}" ] || [ ! -x "$BLOOD_BIN" ]; then
        die "blood ${BLOOD_VERSION} not found. Run scripts/toolchain.sh install, or put blood ${BLOOD_VERSION} on PATH."
    fi
    if ! blood_version_matches "$BLOOD_BIN"; then
        die "expected blood ${BLOOD_VERSION} at ${BLOOD_BIN}, found: $(blood_version_line "$BLOOD_BIN"). Run scripts/toolchain.sh install (HERMAN_BLOOD_HOME=${HERMAN_BLOOD_HOME})."
    fi
    : "${BLOOD_TOOLCHAIN:=local}"
    export BLOOD_TOOLCHAIN BLOOD_BIN
}

resolve_command() {
    local name="$1"
    case "$name" in
        */*) [ -x "$name" ] && { printf '%s\n' "$name"; return 0; }; return 1 ;;
        *) command -v "$name" 2>/dev/null ;;
    esac
}

# Optional wasm-ld for WASM targets. BLOOD_WASM_LD wins; then PATH; then the
# rustup gcc-ld shim used in CONTRACT.txt.
find_wasm_ld() {
    local candidate
    if [ -n "${BLOOD_WASM_LD:-}" ]; then
        [ -x "$BLOOD_WASM_LD" ] || return 1
        printf '%s\n' "$BLOOD_WASM_LD"
        return 0
    fi
    if command -v wasm-ld >/dev/null 2>&1; then
        command -v wasm-ld
        return 0
    fi
    for candidate in \
        "${HOME}"/.rustup/toolchains/*/lib/rustlib/*/bin/gcc-ld/wasm-ld \
        "/Users/aladdin/.rustup/toolchains/stable-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld"; do
        if [ -x "$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

# Read KEY=VALUE lines from .env without executing them. Variables already
# present in the environment win; surrounding single/double quotes are removed.
load_env_file() {
    local env_file="${HERMAN_ENV_FILE:-${ROOT}/.env}"
    [ -f "$env_file" ] || return 0
    local line key value
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        case "$line" in
            ''|'#'*) continue ;;
        esac
        line="${line#export }"
        case "$line" in
            *=*) ;;
            *) continue ;;
        esac
        key="${line%%=*}"
        value="${line#*=}"
        key="${key#"${key%%[![:space:]]*}"}"
        key="${key%"${key##*[![:space:]]}"}"
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        case "$key" in
            ''|[0-9]*|*[!A-Za-z0-9_]*) continue ;;
        esac
        case "$value" in
            \"*\") value="${value#\"}"; value="${value%\"}" ;;
            \'*\') value="${value#\'}"; value="${value%\'}" ;;
        esac
        if ! printenv "$key" >/dev/null 2>&1; then
            export "${key}=${value}"
        fi
    done < "$env_file"
}

ensure_db_parent() {
    local db_path="$1" parent
    [ -n "$db_path" ] || return 0
    parent="$(dirname "$db_path")"
    if [ "$parent" != "." ] && [ ! -d "$parent" ]; then
        mkdir -p "$parent"
    fi
}

# Compile app.main into target/app. release = contract release flags
# (--opt 3 --lto full); fast = --opt 0.
build_app() {
    local mode="${1:-release}"
    require_blood
    cd "$ROOT"
    mkdir -p "${ROOT}/target"
    case "$mode" in
        fast)
            log "$(blood_version_line "$BLOOD_BIN"); blood build app.main -o target/app --opt 0"
            "$BLOOD_BIN" build app.main -o target/app --opt 0
            ;;
        release)
            log "$(blood_version_line "$BLOOD_BIN"); blood build app.main -o target/app --opt 3 --lto full"
            "$BLOOD_BIN" build app.main -o target/app --opt 3 --lto full
            ;;
        *)
            die "unknown build mode: ${mode}"
            ;;
    esac
    [ -x "${ROOT}/target/app" ] || die "build finished without an executable target/app"
}

ensure_app_binary() {
    if [ ! -x "${ROOT}/target/app" ]; then
        log "target/app is missing; building with --opt 0"
        build_app fast
    fi
}
