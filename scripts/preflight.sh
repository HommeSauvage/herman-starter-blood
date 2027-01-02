#!/usr/bin/env bash
# Environment preflight for the Herman Blood starter: one line per fact.
#
# Prints one line per checked fact, prefixed with [ok], [warn], [fail] or [hint].
#   - [fail] issues are fatal and make the script exit 1 (missing or mismatched
#     blood 0.0.30, clang below the platform floor, missing C compiler/linker,
#     structurally invalid module lock/registry, malformed APP_KEY or uncreatable
#     key file (malformed/unsafe/uncreatable), unwritable SQLite path, unwritable
#     storage folder, STORAGE_DISK=s3 without its settings, production without
#     APP_URL while account/email flows are active).
#   - [warn] issues never fail the check (stale package cache, mail gaps in
#     production, TRUST_FORWARDED_HOST risk, unusual APP_ENV, key/2FA caveats,
#     non-persistent storage folder in production, ...).
#   - [hint] lines are actionable notes (worker, dev mailbox, mail defaults).
# Secrets are never printed: RESEND_API_KEY and the AWS keys are reported only as set / not set
# and APP_KEY only as set / key file / malformed (never its value).
#
# Reuses scripts/common.sh for .env loading and toolchain resolution, so it
# agrees with setup.sh, check.sh, build.sh, run.sh and work.sh. When
# scripts/modules.sh is present it delegates module validation to it (local edits
# are advisories, structural errors fail).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/preflight.sh [-h|--help]

Environment preflight for local development and deployment. Prints one line
per fact: blood toolchain, clang (and ld.lld on Linux), locked package cache,
installed modules/registry, APP_ENV / APP_URL / TRUST_FORWARDED_HOST, APP_KEY
or its key file, SQLite path and writability, MAIL_TRANSPORT validity,
RESEND_API_KEY presence (never its value), MAIL_FROM, file storage, and the
mail worker/dev mailbox hints.

Exit code 0 when there is no fatal issue (warnings and hints are allowed),
1 when at least one [fail] line was printed.
EOF
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    '') ;;
    *) die "unknown argument: $1 (try --help)" ;;
esac

load_env_file
cd "$ROOT"

fatal=0
warnings=0

ok()   { printf '[ok]   %s\n' "$*"; }
warn() { printf '[warn] %s\n' "$*"; warnings=$((warnings + 1)); }
fail() { printf '[fail] %s\n' "$*"; fatal=$((fatal + 1)); }
hint() { printf '[hint] %s\n' "$*"; }

# Read a variable (environment wins over .env, already loaded by load_env_file).
# Missing or empty -> fallback; outer whitespace trimmed like app/config.blood.
env_value() {
    local name="$1" fallback="${2:-}" value
    if value="$(printenv "$name" 2>/dev/null)"; then
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        printf '%s' "$value"
    else
        printf '%s' "$fallback"
    fi
}

# True when the named secret is present and not blank. The value is captured
# in a local variable only and is never printed.
secret_present() {
    local value
    value="$(printenv "$1" 2>/dev/null || true)"
    value="$(printf '%s' "$value" | tr -d '[:space:]')"
    [ -n "$value" ]
}

abs_path() {
    case "$1" in
        /*) printf '%s' "$1" ;;
        *) printf '%s' "${ROOT}/$1" ;;
    esac
}

# True when $1 exists and is writable, or when its nearest existing ancestor
# is a writable directory (so mkdir -p can create it later).
writable_or_creatable() {
    local probe="$1" next
    while [ ! -e "$probe" ]; do
        next="$(dirname "$probe")"
        [ "$next" = "$probe" ] && break
        probe="$next"
    done
    [ -w "$probe" ]
}

# Portable file mode (octal digits) for a regular file.
file_mode() {
    case "$(uname -s)" in
        Darwin) stat -f '%Lp' "$1" 2>/dev/null || true ;;
        *) stat -c '%a' "$1" 2>/dev/null || true ;;
    esac
}

# --- platform & toolchain ---------------------------------------------------
platform="$(uname -s)-$(uname -m)"
ok "platform: ${platform}"

configure_toolchain_env || true
blood_ok=0
if [ -z "${BLOOD_BIN:-}" ] || [ ! -x "$BLOOD_BIN" ]; then
    fail "blood: blood ${BLOOD_VERSION} not found (run ./scripts/setup.sh or add it to PATH)"
elif ! blood_version_matches "$BLOOD_BIN"; then
    fail "blood: expected blood ${BLOOD_VERSION} at ${BLOOD_BIN}, found: $(blood_version_line "$BLOOD_BIN")"
else
    ok "blood: $(blood_version_line "$BLOOD_BIN") (${BLOOD_BIN})"
    blood_ok=1
fi

cc_name="${BLOOD_CC:-clang}"
if cc_path="$(resolve_command "$cc_name")"; then
    cc_out="$("$cc_path" --version 2>/dev/null || true)"
    cc_line="${cc_out%%$'\n'*}"
    [ -n "$cc_line" ] || cc_line="$cc_name"
    if cc_reason="$(check_clang_floor "$cc_path")"; then
        if [ "$cc_name" = "clang" ]; then
            ok "clang: ${cc_line} (${cc_path}; floor: $(clang_floor_label))"
        else
            ok "compiler: ${cc_line} (${cc_path}; BLOOD_CC=${cc_name}; floor: $(clang_floor_label))"
        fi
    elif [ "$cc_name" = "clang" ]; then
        fail "clang: ${cc_line} (${cc_path}): ${cc_reason}"
    else
        fail "compiler: ${cc_line} (${cc_path}; BLOOD_CC=${cc_name}): ${cc_reason}"
    fi
else
    fail "clang: '${cc_name}' not found (install clang, or set BLOOD_CC to a working C compiler)"
fi

if [ "$(uname -s)" = "Linux" ]; then
    if lld_path="$(resolve_command ld.lld)"; then
        ok "lld: ${lld_path} (required for --lto release builds on Linux)"
    else
        fail "lld: ld.lld not found (required for --lto release builds on Linux; install lld)"
    fi
fi

# --- project & locked package cache -----------------------------------------
lock_count=0
if [ -f "${ROOT}/package.lock" ]; then
    lock_count="$(grep -c 'hash: "blake3:' "${ROOT}/package.lock" || true)"
    [ -n "$lock_count" ] || lock_count=0
else
    fail "project: package.lock not found in ${ROOT}"
fi
if [ -f "${ROOT}/package.blood" ]; then
    ok "project: ${ROOT}"
else
    fail "project: package.blood not found in ${ROOT} (run this script from the starter)"
fi

cache_dir="${BLOOD_PKG_CACHE:-}"
if [ "$lock_count" = "0" ]; then
    if [ -n "$cache_dir" ]; then
        ok "pkg-cache: no locked packages in package.lock (${cache_dir})"
    else
        ok "pkg-cache: no locked packages in package.lock"
    fi
elif [ -z "$cache_dir" ]; then
    ok "pkg-cache: using blood's default cache (run ./scripts/setup.sh once to fetch packages)"
else
    cached=0
    if [ -d "$cache_dir" ]; then
        while IFS= read -r hash_line; do
            hash="${hash_line#*blake3:}"
            hash="${hash%\"}"
            if [ -d "${cache_dir}/${hash}" ]; then cached=$((cached + 1)); fi
        done <<LOCK_HASHES
$(grep 'hash: "blake3:' "${ROOT}/package.lock" 2>/dev/null || true)
LOCK_HASHES
    fi
    if [ "$lock_count" -gt 0 ] && [ "$cached" -ge "$lock_count" ]; then
        ok "pkg-cache: ${cached}/${lock_count} locked packages cached in ${cache_dir}"
    elif [ -d "$cache_dir" ] && [ -w "$cache_dir" ]; then
        warn "pkg-cache: ${cached}/${lock_count} locked packages cached in ${cache_dir}; run ./scripts/setup.sh to fetch the rest"
    else
        warn "pkg-cache: ${cache_dir} is missing or not writable (${cached}/${lock_count} cached); run ./scripts/setup.sh"
    fi
fi

# --- installed modules ------------------------------------------------------
# Prefer the starter-local manager (scripts/modules.sh); fall back to reading
# modules.lock.json only when the manager is not present yet.
module_ids=""
manager=""
if [ -x "${ROOT}/scripts/modules.sh" ]; then
    manager="scripts/modules.sh"
    module_ids="$("${ROOT}/scripts/modules.sh" installed 2>/dev/null || true)"
elif [ -f "${ROOT}/modules.lock.json" ]; then
    module_ids="$(awk '
        /^  "modules": \{/ { m = 1; next }
        m && /^  \}/ { m = 0 }
        m && /^    "[a-z0-9_]+": \{/ { id = $1; gsub(/[":{]/, "", id); print id }
    ' "${ROOT}/modules.lock.json" 2>/dev/null || true)"
fi
module_ids="$(printf '%s\n' "$module_ids" | grep -v '^[[:space:]]*$' || true)"
module_count="$(printf '%s\n' "$module_ids" | grep -c . || true)"
[ -n "$module_count" ] || module_count=0
if [ "$module_count" -gt 0 ]; then
    module_summary="$(printf '%s\n' "$module_ids" | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
else
    module_summary="none"
fi

has_module() {
    printf '%s\n' "$module_ids" | grep -qx "$1"
}

if [ -n "$manager" ] && [ "$blood_ok" = "1" ]; then
    validate_out=""
    if validate_out="$("${ROOT}/scripts/modules.sh" validate 2>&1)"; then
        warn_count="$(printf '%s\n' "$validate_out" | grep -c '^Warning:' || true)"
        [ -n "$warn_count" ] || warn_count=0
        if [ "$warn_count" -gt 0 ]; then
            ok "modules: ${module_count} installed (${module_summary}); lock/registry valid with ${warn_count} advisory warning(s) (lock drift/untracked residue; run ./scripts/modules.sh validate)"
        else
            ok "modules: ${module_count} installed (${module_summary}); lock, files and generated registry in sync"
        fi
    else
        detail="$(printf '%s\n' "$validate_out" | grep -m 1 -E '^(Error|error):' || true)"
        if [ -n "$detail" ]; then
            fail "modules: ${module_count} installed (${module_summary}); ./scripts/modules.sh validate failed — ${detail}"
        else
            fail "modules: ${module_count} installed (${module_summary}); ./scripts/modules.sh validate failed (run it for details)"
        fi
    fi
elif [ -n "$manager" ]; then
    warn "modules: ${module_count} installed (${module_summary}); scripts/modules.sh validate skipped because blood ${BLOOD_VERSION} is unavailable"
else
    ok "modules: ${module_count} installed (${module_summary}); scripts/modules.sh not present (list read from modules.lock.json)"
fi

# --- effective config -------------------------------------------------------
app_name="$(sed -n 's/^pub const NAME: str = "\(.*\)"$/\1/p' "${ROOT}/app/brand.blood")"
app_env="$(env_value APP_ENV local)"
app_url="$(env_value APP_URL '')"
trust="$(env_value TRUST_FORWARDED_HOST '')"
db_path="$(env_value DATABASE_PATH data/app.db)"

case "$app_env" in
    local) ok "app-env: local (dev mode; session cookie is not Secure, HOST defaults to 127.0.0.1)" ;;
    production) ok "app-env: production (secure __Host- cookies, HOST defaults to 0.0.0.0, dev mailbox disabled, no tokens in HTML)" ;;
    *) warn "app-env: '${app_env}' is not local or production; treated as dev mode (APP_ENV=production enables secure cookies)" ;;
esac

if [ -z "$app_url" ]; then
    if [ "$app_env" = "production" ]; then
        # Account/email flows are fail-closed without APP_URL in production: registration returns
        # 503, reset/verification emails are not sent, passkey sign-in returns 503. Treat a
        # missing origin as fatal when those flows are active (passkeys installed or mail on).
        app_url_mail_live=0
        _mt_raw="$(env_value MAIL_TRANSPORT '')"
        _mt="$(printf '%s' "$_mt_raw" | tr '[:upper:]' '[:lower:]')"
        case "$_mt" in
            log) app_url_mail_live=1 ;;
            resend) if secret_present RESEND_API_KEY; then app_url_mail_live=1; fi ;;
        esac
        if has_module passkeys || [ "$app_url_mail_live" = "1" ]; then
            fail "app-url: APP_URL is required in production: without it registration returns 503, reset/verification emails are not sent, and passkey sign-in returns 503 (set the public https origin)"
        else
            warn "app-url: APP_URL is unset; production registration/reset/verification email flows stay disabled and passkey sign-in returns 503 (set the public https origin)"
        fi
    else
        ok "app-url: unset (absolute links fall back to the request Host locally; passkeys derive the relying party from Origin/Host)"
    fi
else
    case "$app_url" in
        https://?*) ok "app-url: ${app_url}" ;;
        http://?*)
            if [ "$app_env" = "production" ]; then
                if has_module passkeys; then
                    warn "app-url: '${app_url}' uses http in production; passkeys need an https origin (WebAuthn) and email links expect it too"
                else
                    warn "app-url: '${app_url}' uses http in production; email links and passkeys expect the public https origin"
                fi
            else
                ok "app-url: ${app_url}"
            fi
            ;;
        *) warn "app-url: '${app_url}' is not an http(s) URL; absolute links will be malformed" ;;
    esac
fi

case "$trust" in
    1)
        if [ "$app_env" = "production" ]; then
            ok "trust-forwarded-host: on (X-Forwarded-Host/For trusted for CSRF origin, IP throttles and audit IPs; keep the app behind the trusted proxy)"
        else
            warn "trust-forwarded-host: on in local env; only enable behind a trusted proxy that overwrites X-Forwarded-Host/X-Forwarded-For"
        fi
        ;;
    ''|0) ok "trust-forwarded-host: off (Origin must match Host; X-Forwarded-* ignored)" ;;
    *) warn "trust-forwarded-host: '${trust}' is ignored (only 1 enables forwarded-host/forwarded-for trust)" ;;
esac

# --- application key (encrypts TOTP secrets) --------------------------------
app_key="$(env_value APP_KEY '')"
if [ -n "$app_key" ]; then
    key_len=${#app_key}
    key_hex=0
    case "$app_key" in
        *[!0-9A-Fa-f]*) key_hex=0 ;;
        *) key_hex=1 ;;
    esac
    if [ "$key_len" -eq 64 ] && [ "$key_hex" = "1" ]; then
        ok "app-key: APP_KEY set (value hidden; 32-byte hex)"
    elif [ "$key_len" -ge 43 ] && [ "$key_len" -le 44 ]; then
        ok "app-key: APP_KEY set (value hidden; base64/base64url)"
    else
        fail "app-key: APP_KEY is set but does not look like 32 bytes (64 hex or 43-44 base64 chars); startup exits with a configuration error"
    fi
elif [ "$db_path" = ":memory:" ]; then
    if [ "$app_env" = "production" ]; then
        fail "app-key: APP_KEY is unset with in-memory SQLite in production (no app.key path); startup exits with a configuration error"
    else
        warn "app-key: APP_KEY unset with in-memory SQLite; startup warns and TOTP/2FA is unavailable"
    fi
else
    db_abs="$(abs_path "$db_path")"
    db_dir="$(dirname "$db_abs")"
    key_file="${db_dir}/app.key"
    if [ -d "$db_abs" ]; then
        db_dir="$db_abs"
        key_file="${db_dir}/app.key"
    fi
    case "$db_path" in
        */*) key_display="${db_path%/*}/app.key" ;;
        *) key_display="app.key" ;;
    esac
    if [ -f "$key_file" ]; then
        key_size="$(wc -c < "$key_file" | tr -d ' ')"
        [ -n "$key_size" ] || key_size=0
        key_mode="$(file_mode "$key_file")"
        m3="$(printf '%s' "$key_mode" | tail -c 3)"
        key_mode_ok=0
        case "$m3" in
            600|400|700|500) key_mode_ok=1 ;;
        esac
        # Validate the file content without printing it: 64 hex chars or base64/base64url
        # decoding to 32 bytes (the auto-generated file is 64 hex chars + newline).
        key_content=""
        if [ "$key_size" -gt 0 ] && [ "$key_size" -le 200 ]; then
            key_content="$(tr -d '[:space:]' < "$key_file" 2>/dev/null || true)"
        fi
        key_content_ok=0
        key_len=${#key_content}
        key_hex=0
        case "$key_content" in
            *[!0-9A-Fa-f]*) key_hex=0 ;;
            *) key_hex=1 ;;
        esac
        if [ "$key_len" -eq 64 ] && [ "$key_hex" = "1" ]; then key_content_ok=1; fi
        if [ "$key_len" -ge 43 ] && [ "$key_len" -le 44 ]; then key_content_ok=1; fi
        if [ "$key_mode_ok" = "0" ]; then
            fail "app-key: key file ${key_display} has unsafe permissions (${key_mode:-unknown}); group/other access is rejected and startup exits with a configuration error — chmod 600 it"
        elif [ "$key_content_ok" = "0" ]; then
            fail "app-key: key file ${key_display} is empty or malformed (expected 64 hex chars or 32-byte base64); startup exits with a configuration error — set APP_KEY or restore the key file"
        else
            ok "app-key: key file ${key_display} (mode ${key_mode}; value hidden; keep it with SQLite)"
        fi
    elif writable_or_creatable "$key_file"; then
        ok "app-key: APP_KEY unset; ${key_display} will be generated on first boot (mode 600; keep it with SQLite)"
    else
        fail "app-key: APP_KEY unset and ${key_display} cannot be created (SQLite directory not writable); startup exits with a configuration error (set APP_KEY or make the DB directory writable)"
    fi
fi

# --- database ---------------------------------------------------------------
if [ "$db_path" = ":memory:" ]; then
    ok "db: :memory: (in-memory SQLite; nothing persists)"
else
    db_abs="$(abs_path "$db_path")"
    if [ -e "$db_abs" ]; then
        if [ -w "$db_abs" ]; then
            ok "db: ${db_path} (exists, writable)"
        else
            fail "db: ${db_path} exists but is not writable (SQLite needs read/write access)"
        fi
    elif writable_or_creatable "$db_abs"; then
        ok "db: ${db_path} (not created yet; parent writable; migrations create it)"
    else
        fail "db: ${db_path} parent directory is not writable (set DATABASE_PATH to a writable path)"
    fi
fi

# --- file storage -----------------------------------------------------------
# The same rules as app/config.blood: the local disk is a storage folder beside the SQLite file,
# and the S3 disk takes its settings from the usual AWS_* variables.
if has_module storage; then
    storage_disk="$(env_value STORAGE_DISK local)"
    [ -n "$storage_disk" ] || storage_disk=local
    case "$db_path" in
        :memory:|'') storage_dir="data/storage" ;;
        */*) storage_dir="$(dirname "$db_path")/storage" ;;
        *) storage_dir="storage" ;;
    esac
    case "$storage_disk" in
        local)
            storage_abs="$(abs_path "$storage_dir")"
            if [ -d "$storage_abs" ] && [ -w "$storage_abs" ]; then
                ok "storage: local disk in ${storage_dir} (exists, writable)"
            elif [ ! -e "$storage_abs" ] && writable_or_creatable "$storage_abs"; then
                ok "storage: local disk in ${storage_dir} (created on the first upload)"
            else
                fail "storage: ${storage_dir} is not a writable folder"
            fi
            if [ "$app_env" = "production" ]; then
                case "$storage_dir" in
                    /data/*) hint "storage: files are on the /data volume, but the platform's database backup does not include them (blood-deploy skill)" ;;
                    *) warn "storage: ${storage_dir} is not under /data, so files vanish when the container is replaced (set DATABASE_PATH=/data/db)" ;;
                esac
            fi
            ;;
        s3)
            storage_missing=""
            for name in AWS_BUCKET AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY; do
                [ -n "$(env_value "$name" '')" ] || storage_missing="${storage_missing} ${name}"
            done
            storage_endpoint="$(env_value AWS_ENDPOINT_URL_S3 '')"
            if [ -n "$storage_missing" ]; then
                fail "storage: STORAGE_DISK=s3 is missing${storage_missing}"
            else
                case "$storage_endpoint" in
                    ''|https://*) ok "storage: S3 bucket $(env_value AWS_BUCKET '') (credentials set; not contacted)" ;;
                    http://*)
                        if [ "$app_env" = "production" ]; then
                            warn "storage: AWS_ENDPOINT_URL_S3 uses http, so files travel unencrypted and outgoing requests may reach private addresses"
                        else
                            ok "storage: S3 bucket $(env_value AWS_BUCKET '') over http (local server; not contacted)"
                        fi
                        ;;
                    *) fail "storage: AWS_ENDPOINT_URL_S3 must start with https:// (or http:// for a local server)" ;;
                esac
            fi
            ;;
        *) fail "storage: STORAGE_DISK must be local or s3" ;;
    esac
fi

# --- passkeys (relying party readiness) -------------------------------------
if has_module passkeys; then
    if [ -n "$app_url" ]; then
        ok "passkeys: module installed (routes 500-508; browser JS at /passkeys/client.js; no public/passkeys.js asset; relying party from APP_URL, request Host must match)"
    elif [ "$app_env" = "production" ]; then
        warn "passkeys: module installed in production without APP_URL (sign-in page/ceremonies return 503 not_configured; see app-url above)"
    else
        ok "passkeys: module installed (routes 500-508; browser JS at /passkeys/client.js; no public/passkeys.js asset; relying party derived from local Origin/Host)"
    fi
fi

# --- mail -------------------------------------------------------------------
mail_installed=0
if has_module mail; then mail_installed=1; fi
mail_transport_raw="$(env_value MAIL_TRANSPORT '')"
mail_transport="$(printf '%s' "$mail_transport_raw" | tr '[:upper:]' '[:lower:]')"
if [ -z "$mail_transport" ]; then
    if [ "$app_env" = "production" ]; then mail_transport="none"; else mail_transport="log"; fi
    mail_defaulted=1
else
    mail_defaulted=0
fi
if secret_present RESEND_API_KEY; then resend_key=1; else resend_key=0; fi

if [ "$mail_installed" = "0" ]; then
    case "$mail_transport" in
        none|log|resend) ok "mail-transport: ${mail_transport} (configured, but the mail module is not installed — email features are unavailable)" ;;
        *) warn "mail-transport: '${mail_transport}' is invalid (expected none|log|resend); the mail module is not installed either" ;;
    esac
else
    case "$mail_transport" in
        none)
            if [ "$app_env" = "production" ]; then
                warn "mail-transport: none — email delivery is unavailable in production; verification, password reset, invitations and security alerts by email stay disabled"
            else
                ok "mail-transport: none (outbox disabled; auth falls back to inline dev links)"
            fi
            ;;
        log)
            if [ "$app_env" = "production" ]; then
                warn "mail-transport: log — messages are printed to stderr and not delivered; fine for staging, not for real users"
            else
                ok "mail-transport: log (default locally; messages print to stderr, dev links also render inline)"
            fi
            ;;
        resend)
            if [ "$resend_key" = "1" ]; then
                ok "mail-transport: resend (available; RESEND_API_KEY set)"
            else
                warn "mail-transport: resend — unavailable because RESEND_API_KEY is not set"
            fi
            ;;
        *)
            if [ "$app_env" = "production" ]; then
                warn "mail-transport: '${mail_transport}' is invalid (expected none|log|resend); treated as none, so production email is unavailable"
            else
                warn "mail-transport: '${mail_transport}' is invalid (expected none|log|resend); treated as none (outbox disabled)"
            fi
            ;;
    esac
fi
if [ "$mail_defaulted" = "1" ]; then
    hint "mail-transport: unset, defaulted to '${mail_transport}' for APP_ENV=${app_env}"
fi

if [ "$resend_key" = "1" ]; then
    if [ "$mail_transport" = "resend" ]; then
        ok "resend-api-key: set (value hidden)"
    else
        ok "resend-api-key: set (value hidden; not used while MAIL_TRANSPORT=${mail_transport})"
    fi
else
    if [ "$mail_transport" = "resend" ]; then
        warn "resend-api-key: not set (required when MAIL_TRANSPORT=resend)"
    else
        ok "resend-api-key: not set (only needed for MAIL_TRANSPORT=resend)"
    fi
fi

mail_from="$(env_value MAIL_FROM '')"
[ -n "$mail_from" ] || mail_from="noreply@example.com"
mail_from_name="$(env_value MAIL_FROM_NAME '')"
[ -n "$mail_from_name" ] || mail_from_name="$app_name"
mail_from_valid=1
case "$mail_from" in
    ?*@?*.?*) ;;
    *) mail_from_valid=0 ;;
esac
case "$mail_from" in
    *' '*|*$'\n'*|*$'\r'*|*'<'*|*'>'*) mail_from_valid=0 ;;
esac
if [ "$mail_from_valid" = "1" ]; then
    ok "mail-from: ${mail_from} (${mail_from_name})"
elif [ "$mail_transport" = "log" ] || [ "$mail_transport" = "resend" ]; then
    warn "mail-from: '${mail_from}' does not look like a plain email address; check MAIL_FROM"
else
    ok "mail-from: ${mail_from} (not used while MAIL_TRANSPORT=${mail_transport})"
fi

# --- worker & dev mailbox hints ---------------------------------------------
if [ "${QUEUE_WORKER_ENABLED:-true}" = "false" ]; then
    warn "worker: QUEUE_WORKER_ENABLED=false; email and jobs wait until you run ./target/app work --watch"
else
    ok "worker: the web server runs email and background jobs"
fi
if [ -f "${ROOT}/herman.yaml" ] && grep -q '^schedules:' "${ROOT}/herman.yaml"; then
    fail "herman.yaml: hosting does not run schedules; use app.jobs instead (.agents/skills/blood-jobs/SKILL.md)"
fi
if [ "$mail_installed" = "1" ]; then
    if [ "$app_env" = "local" ]; then
        hint "mail-dev: GET /dev/mailbox lists the 50 most recent outbox rows including bodies (local only)"
    elif [ "$app_env" != "production" ]; then
        hint "mail-dev: GET /dev/mailbox lists recent outbox rows (non-local dev requires sign-in; 404 in production)"
    fi
else
    hint "mail: module not installed; email features are unavailable"
fi

# --- summary ----------------------------------------------------------------
if [ "$fatal" -gt 0 ]; then
    printf '[fail] preflight: %d fatal issue(s), %d warning(s)\n' "$fatal" "$warnings"
    exit 1
fi
printf '[ok]   preflight: passed (%d warning(s))\n' "$warnings"
