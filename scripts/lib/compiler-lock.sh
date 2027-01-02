# shellcheck shell=bash
# Compiler serialization for the starter scripts (bash 3.2; macOS + Linux).
#
# Blood's compiler is RAM-heavy (cold native test ~4 GB, cold fast build ~3 GB),
# so every heavy compiler call runs under one exclusive kernel lock
# (target/.compiler.lock by default; set BLOOD_COMPILER_LOCK_FILE to share one lock
# across copies). The kernel drops the lock when the holding process
# exits, including SIGKILL, so there is no stale-lock state to clean up: a
# leftover lock file is just an unlocked inode and the next compiler takes it.
#
# macOS has no flock(1): use lockf(1) on Darwin and flock(1) on Linux. Both lock
# fd 9 of the calling shell (BSD flock(2) semantics), and children inherit fd 9,
# so an interrupted parent cannot release the lock while its compiler child is
# still running. BLOOD_COMPILER_LOCK_HELD=1 is exported while a shell owns the
# lock so nested calls (check.sh -> build_app) skip re-locking; the inherited fd
# keeps the lock held for them. Do not hold the lock while serving: build via
# with_compiler_lock (a subshell) before exec'ing target/app.
#
# Public helpers: lock_compiler (acquire in this shell; reentrant) and
# with_compiler_lock CMD... (run CMD in a locked subshell; return its status).
# BLOOD_COMPILER_LOCK_TIMEOUT (seconds, default 900; 0 = fail at once) bounds
# waiting; waits are announced on stderr with the [blood] prefix.

if [ -z "${ROOT:-}" ]; then
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fi

BLOOD_COMPILER_LOCK_TIMEOUT_DEFAULT=900
BLOOD_COMPILER_LOCK_FILE="${BLOOD_COMPILER_LOCK_FILE:-${ROOT}/target/.compiler.lock}"
_BLOOD_LOCK_TOOL=""

_blood_lock_log() { printf '[blood] %s\n' "$*" >&2; }

# Try fd 9 without waiting ($1=try), or wait up to $2 seconds ($1=wait).
_blood_lock_fd() {
    if [ "$_BLOOD_LOCK_TOOL" = flock ]; then
        if [ "$1" = try ]; then flock -n 9; else flock -w "$2" 9; fi
    elif [ "$1" = try ]; then
        lockf -s -t 0 9
    else
        lockf -s -t "$2" 9
    fi
}

lock_compiler() {
    local timeout="${BLOOD_COMPILER_LOCK_TIMEOUT:-${BLOOD_COMPILER_LOCK_TIMEOUT_DEFAULT}}" started=0 elapsed=0 lock_dir=""
    if [ "${BLOOD_COMPILER_LOCK_HELD:-0}" = "1" ]; then
        return 0
    fi
    case "$timeout" in
        ''|*[!0-9]*)
            _blood_lock_log "error: BLOOD_COMPILER_LOCK_TIMEOUT must be a non-negative integer number of seconds (got: ${timeout})"
            return 1
            ;;
    esac
    timeout="$(printf '%s' "$timeout" | sed 's/^0*//')"
    [ -n "$timeout" ] || timeout=0
    if [ -z "$_BLOOD_LOCK_TOOL" ]; then
        if [ "$(uname -s)" = Darwin ] && command -v lockf >/dev/null 2>&1; then
            _BLOOD_LOCK_TOOL=lockf
        elif command -v flock >/dev/null 2>&1; then
            _BLOOD_LOCK_TOOL=flock
        elif command -v lockf >/dev/null 2>&1; then
            _BLOOD_LOCK_TOOL=lockf
        fi
    fi
    if [ -z "$_BLOOD_LOCK_TOOL" ]; then
        _blood_lock_log "error: no OS file lock tool found (need flock on Linux or lockf on macOS)"
        return 1
    fi
    lock_dir="$(dirname "$BLOOD_COMPILER_LOCK_FILE")"
    if ! mkdir -p "$lock_dir" 2>/dev/null; then
        _blood_lock_log "error: cannot create ${lock_dir} for the compiler lock"
        return 1
    fi
    exec 9>>"$BLOOD_COMPILER_LOCK_FILE" || {
        _blood_lock_log "error: cannot open compiler lock ${BLOOD_COMPILER_LOCK_FILE}"
        return 1
    }
    if ! _blood_lock_fd try; then
        if [ "$timeout" = "0" ]; then
            exec 9>&-
            _blood_lock_log "error: compiler lock is busy (another Blood compile is running); not waiting because BLOOD_COMPILER_LOCK_TIMEOUT=0"
            return 1
        fi
        _blood_lock_log "waiting for compiler lock (another Blood compile is running); timeout ${timeout}s (BLOOD_COMPILER_LOCK_TIMEOUT)"
        started="$(date +%s 2>/dev/null || printf '0')"
        if ! _blood_lock_fd wait "$timeout"; then
            elapsed=$(( $(date +%s 2>/dev/null || printf '0') - started ))
            [ "$elapsed" -ge 0 ] || elapsed=0
            exec 9>&-
            _blood_lock_log "error: timed out after ${elapsed}s waiting for compiler lock (another Blood compile is still running; lock: ${BLOOD_COMPILER_LOCK_FILE})"
            return 1
        fi
        elapsed=$(( $(date +%s 2>/dev/null || printf '0') - started ))
        [ "$elapsed" -ge 0 ] || elapsed=0
        _blood_lock_log "compiler lock acquired after ${elapsed}s"
    fi
    BLOOD_COMPILER_LOCK_HELD=1
    export BLOOD_COMPILER_LOCK_HELD
    return 0
}

# Run CMD in a subshell that holds the lock (or directly when an ancestor
# already holds it). The lock lives only while CMD runs, so a caller may exec a
# server afterwards without inheriting fd 9.
with_compiler_lock() {
    if [ "$#" -lt 1 ]; then
        _blood_lock_log "error: with_compiler_lock needs a command"
        return 2
    fi
    if [ "${BLOOD_COMPILER_LOCK_HELD:-0}" = "1" ]; then
        "$@"
        return $?
    fi
    (
        lock_compiler || exit $?
        "$@"
    )
}
