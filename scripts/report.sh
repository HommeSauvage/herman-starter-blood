#!/usr/bin/env bash
# Agent report for the Herman Blood starter: one concise JSON line, fast and safe.
#
# Read-only snapshot for wizard agents: toolchain, effective env, installed
# modules, route/test counts, mail configuration and worker status (never
# secrets), APP_KEY source, uploads directory, public assets, and whether
# target/app is built/stale. Module listing goes through scripts/modules.sh
# when present (falling back to reading modules.lock.json only if it is absent);
# validation/removal belong to that manager, not this script.
#
# Never prints RESEND_API_KEY, APP_KEY, DEMO_PASSWORD, or any other secret value.
# Always exits 0 when the snapshot was produced (missing pieces become null or
# false), so agents can call it before setup has run.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

usage() {
    cat <<'EOF'
Usage: scripts/report.sh [-h|--help]

Prints one JSON line describing the starter environment:
  generatedAt, root, toolchain (blood/clang/pkg cache), env (APP_ENV, APP_URL,
  DATABASE_PATH, host/port, ...), modules, authEnabled, modulesSource, routes,
  tests, mail (module/transport/available/from/devMailbox/worker; no secret
  values), auth.appKey (source only), passkeys (module/client/rpConfigured),
  uploads, assets, executable (target/app exists, bytes, stale), localManager.

Read-only and fast: no build, no network. Exit code 0 when the snapshot is
printed.
EOF
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    '') ;;
    *) die "unknown argument: $1 (try --help)" ;;
esac

load_env_file
cd "$ROOT"
TAB="$(printf '\t')"

# --- helpers ----------------------------------------------------------------
# JSON string with quotes; control characters are collapsed to spaces and
# backslashes/quotes are escaped. Uses sed so it is correct on bash 3.2.
json_str() {
    local escaped
    escaped="$(printf '%s' "$1" | tr '\n\r\t' '   ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
    printf '"%s"' "$escaped"
}

json_str_or_null() {
    if [ -z "$1" ]; then printf 'null'; else json_str "$1"; fi
}

json_bool() {
    if [ "$1" = "1" ]; then printf 'true'; else printf 'false'; fi
}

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

writable_or_creatable() {
    local probe="$1" next
    while [ ! -e "$probe" ]; do
        next="$(dirname "$probe")"
        [ "$next" = "$probe" ] && break
        probe="$next"
    done
    [ -w "$probe" ]
}

file_mode() {
    case "$(uname -s)" in
        Darwin) stat -f '%Lp' "$1" 2>/dev/null || true ;;
        *) stat -c '%a' "$1" 2>/dev/null || true ;;
    esac
}

# --- toolchain --------------------------------------------------------------
configure_toolchain_env || true
if [ -n "${BLOOD_BIN:-}" ] && [ -x "$BLOOD_BIN" ]; then
    blood_line="$(blood_version_line "$BLOOD_BIN")"
    if blood_version_matches "$BLOOD_BIN"; then blood_ok=1; else blood_ok=0; fi
    blood_path="$BLOOD_BIN"
else
    blood_line=""
    blood_ok=0
    blood_path=""
fi

cc_name="${BLOOD_CC:-clang}"
clang_line=""
if cc_path="$(resolve_command "$cc_name")"; then
    cc_out="$("$cc_path" --version 2>/dev/null || true)"
    clang_line="${cc_out%%$'\n'*}"
fi

lock_count=0
if [ -f "${ROOT}/package.lock" ]; then
    lock_count="$(grep -c 'hash: "blake3:' "${ROOT}/package.lock" || true)"
    [ -n "$lock_count" ] || lock_count=0
fi
cache_dir="${BLOOD_PKG_CACHE:-}"
cached_count=0
if [ -n "$cache_dir" ] && [ -d "$cache_dir" ] && [ "$lock_count" -gt 0 ]; then
    while IFS= read -r hash_line; do
        hash="${hash_line#*blake3:}"
        hash="${hash%\"}"
        if [ -d "${cache_dir}/${hash}" ]; then cached_count=$((cached_count + 1)); fi
    done <<LOCK_HASHES
$(grep 'hash: "blake3:' "${ROOT}/package.lock" 2>/dev/null || true)
LOCK_HASHES
fi

# --- effective env ----------------------------------------------------------
app_name="$(sed -n 's/^pub const NAME: str = "\(.*\)"$/\1/p' "${ROOT}/app/brand.blood")"
app_env="$(env_value APP_ENV local)"
app_url="$(env_value APP_URL '')"
db_path="$(env_value DATABASE_PATH data/app.db)"
trust_raw="$(env_value TRUST_FORWARDED_HOST '')"
if [ "$trust_raw" = "1" ]; then trust=1; else trust=0; fi
host_default="127.0.0.1"
if [ "$app_env" = "production" ]; then host_default="0.0.0.0"; fi
host="$(env_value HOST "$host_default")"
port_raw="$(env_value PORT 8080)"
case "$port_raw" in
    ''|*[!0-9]*) port=8080 ;;
    *) port="$port_raw" ;;
esac

# --- modules: local manager first, lockfile fallback only if absent --------
module_ids=""
modules_source=""
manager_tool=0
manager_script=0
if [ -f "${ROOT}/tools/modules.blood" ]; then manager_tool=1; fi
if [ -x "${ROOT}/scripts/modules.sh" ]; then manager_script=1; fi
if [ "$manager_script" = "1" ]; then
    module_ids="$("${ROOT}/scripts/modules.sh" installed 2>/dev/null || true)"
    modules_source="scripts/modules.sh"
elif [ -f "${ROOT}/modules.lock.json" ]; then
    module_ids="$(awk '
        /^  "modules": \{/ { m = 1; next }
        m && /^  \}/ { m = 0 }
        m && /^    "[a-z0-9_]+": \{/ { id = $1; gsub(/[":{]/, "", id); print id }
    ' "${ROOT}/modules.lock.json" 2>/dev/null || true)"
    modules_source="modules.lock.json"
fi
module_ids="$(printf '%s\n' "$module_ids" | grep -v '^[[:space:]]*$' || true)"
module_count="$(printf '%s\n' "$module_ids" | grep -c . || true)"
[ -n "$module_count" ] || module_count=0
modules_json=""
if [ -n "$module_ids" ]; then
    modules_json="$(printf '%s\n' "$module_ids" | while IFS= read -r mid; do
        [ -n "$mid" ] || continue
        printf '%s,' "$(json_str "$mid")"
    done)"
    modules_json="${modules_json%,}"
fi

has_module() {
    printf '%s\n' "$module_ids" | grep -qx "$1"
}

auth_enabled=0
if [ -f "${ROOT}/app/modules.blood" ] && grep -q '^pub const AUTH_ENABLED: bool = true' "${ROOT}/app/modules.blood"; then
    auth_enabled=1
fi

# --- routes & tests ---------------------------------------------------------
core_routes=0
if [ -f "${ROOT}/app/routes.blood" ]; then
    core_routes="$(grep -cE '^[[:space:]]*b\.add\(' "${ROOT}/app/routes.blood" 2>/dev/null || true)"
    [ -n "$core_routes" ] || core_routes=0
fi
module_routes=0
for f in "${ROOT}"/modules/*/*.blood; do
    [ -f "$f" ] || continue
    n="$(grep -cE '^[[:space:]]*b\.add\(' "$f" 2>/dev/null || true)"
    [ -n "$n" ] || n=0
    module_routes=$((module_routes + n))
done
total_routes=$((core_routes + module_routes))

test_total=0
if [ -d "${ROOT}/tests" ]; then
    test_total="$(grep -rhoE '^[[:space:]]*test "' "${ROOT}/tests" 2>/dev/null | wc -l | tr -d ' ')"
    [ -n "$test_total" ] || test_total=0
fi
test_core=0
if [ -f "${ROOT}/tests/core_tests.blood" ]; then
    test_core="$(grep -cE '^[[:space:]]*test "' "${ROOT}/tests/core_tests.blood" 2>/dev/null || true)"
    [ -n "$test_core" ] || test_core=0
fi
test_modules=$((test_total - test_core))

# --- auth app key (source only; never the value) ----------------------------
app_key="$(env_value APP_KEY '')"
key_source="unset"
key_ok=0
key_file_out=""
key_mode_out=""
if [ -n "$app_key" ]; then
    key_source="env"
    key_len=${#app_key}
    key_hex=0
    case "$app_key" in
        *[!0-9A-Fa-f]*) key_hex=0 ;;
        *) key_hex=1 ;;
    esac
    if { [ "$key_len" -eq 64 ] && [ "$key_hex" = "1" ]; } || { [ "$key_len" -ge 43 ] && [ "$key_len" -le 44 ]; }; then
        key_ok=1
    fi
elif [ "$db_path" = ":memory:" ]; then
    key_source="unset"
    key_ok=0
else
    db_abs="$(abs_path "$db_path")"
    db_dir="$(dirname "$db_abs")"
    if [ -d "$db_abs" ]; then db_dir="$db_abs"; fi
    key_file="${db_dir}/app.key"
    case "$db_path" in
        */*) key_file_out="${db_path%/*}/app.key" ;;
        *) key_file_out="app.key" ;;
    esac
    if [ -f "$key_file" ]; then
        key_source="file"
        key_mode_out="$(file_mode "$key_file")"
        key_size="$(wc -c < "$key_file" | tr -d ' ')"
        [ -n "$key_size" ] || key_size=0
        m3="$(printf '%s' "$key_mode_out" | tail -c 3)"
        case "$m3" in
            600|400|700|500) key_mode_ok=1 ;;
            *) key_mode_ok=0 ;;
        esac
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
        if [ "$key_mode_ok" = "1" ] && [ "$key_content_ok" = "1" ]; then key_ok=1; fi
    elif writable_or_creatable "$key_file"; then
        key_source="unset"
        key_ok=1
    else
        key_source="unset"
        key_ok=0
    fi
fi

# --- mail (no secrets) ------------------------------------------------------
mail_module=0
if has_module mail; then mail_module=1; fi
mail_transport_raw="$(env_value MAIL_TRANSPORT '')"
mail_transport="$(printf '%s' "$mail_transport_raw" | tr '[:upper:]' '[:lower:]')"
if [ -z "$mail_transport" ]; then
    if [ "$app_env" = "production" ]; then mail_transport="none"; else mail_transport="log"; fi
elif [ "$mail_transport" != "log" ] && [ "$mail_transport" != "resend" ] && [ "$mail_transport" != "none" ]; then
    mail_transport="none"
fi
if secret_present RESEND_API_KEY; then resend_key=1; else resend_key=0; fi
mail_available=0
if [ "$mail_module" = "1" ]; then
    case "$mail_transport" in
        log) mail_available=1 ;;
        resend) if [ "$resend_key" = "1" ]; then mail_available=1; fi ;;
    esac
fi
work_scheduled=0
if [ -f "${ROOT}/herman.yaml" ] && grep -q 'target/app work' "${ROOT}/herman.yaml"; then work_scheduled=1; fi
worker_script=""
if [ -f "${ROOT}/scripts/work.sh" ]; then worker_script="scripts/work.sh"; fi
worker_modules=""
if [ -f "${ROOT}/app/modules.blood" ]; then
    worker_modules="$(grep -oE 'app\.modules\.[a-z0-9_]+\.work\(' "${ROOT}/app/modules.blood" 2>/dev/null | sed -E 's/^app\.modules\.([a-z0-9_]+)\.work\($/\1/' | sort -u || true)"
fi
if [ -z "$worker_modules" ] && [ "$mail_module" = "1" ]; then worker_modules="mail"; fi
worker_modules_json=""
if [ -n "$worker_modules" ]; then
    worker_modules_json="$(printf '%s\n' "$worker_modules" | while IFS= read -r wid; do
        [ -n "$wid" ] || continue
        printf '%s,' "$(json_str "$wid")"
    done)"
    worker_modules_json="${worker_modules_json%,}"
fi
dev_mailbox=""
if [ "$mail_module" = "1" ] && [ "$app_env" != "production" ]; then dev_mailbox="/dev/mailbox"; fi

# --- passkeys (module availability + relying-party readiness) ---------------
passkeys_module=0
if has_module passkeys; then passkeys_module=1; fi
passkeys_client=""
if [ "$passkeys_module" = "1" ]; then passkeys_client="/passkeys/client.js"; fi
rp_configured=0
if [ -n "$app_url" ] || [ "$app_env" != "production" ]; then rp_configured=1; fi

# --- uploads ----------------------------------------------------------------
uploads_override="$(env_value UPLOADS_DIR '')"
if [ -n "$uploads_override" ]; then
    uploads_dir="$uploads_override"
else
    case "$db_path" in
        :memory:|'') uploads_dir="data/uploads" ;;
        *)
            db_parent="$(dirname "$db_path")"
            if [ "$db_parent" = "." ]; then uploads_dir="data/uploads"; else uploads_dir="${db_parent}/uploads"; fi
            ;;
    esac
fi
uploads_abs="$(abs_path "$uploads_dir")"
uploads_exists=0
uploads_writable=0
if [ -d "$uploads_abs" ]; then
    uploads_exists=1
    if [ -w "$uploads_abs" ]; then uploads_writable=1; fi
elif writable_or_creatable "$uploads_abs"; then
    uploads_writable=1
fi
uploads_module=0
if has_module uploads; then uploads_module=1; fi

# --- assets & executable ----------------------------------------------------
assets_json=""
if [ -d "${ROOT}/public" ]; then
    for f in "${ROOT}"/public/*; do
        [ -f "$f" ] || continue
        name="$(basename "$f")"
        if [ -n "$assets_json" ]; then assets_json="${assets_json},$(json_str "$name")"; else assets_json="$(json_str "$name")"; fi
    done
fi

exe_exists=0
exe_bytes=0
exe_stale=0
if [ -x "${ROOT}/target/app" ]; then
    exe_exists=1
    exe_bytes="$(wc -c < "${ROOT}/target/app" | tr -d ' ')"
    [ -n "$exe_bytes" ] || exe_bytes=0
    if find "${ROOT}/app" "${ROOT}/modules" "${ROOT}/package.blood" "${ROOT}/package.lock" -type f -newer "${ROOT}/target/app" 2>/dev/null | grep -q .; then
        exe_stale=1
    fi
fi

# --- emit one JSON line -----------------------------------------------------
generated_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
json="{\"generatedAt\":$(json_str "$generated_at")"
json="${json},\"root\":$(json_str "$ROOT")"
json="${json},\"toolchain\":{\"blood\":$(json_str_or_null "$blood_line"),\"expected\":$(json_str "$BLOOD_VERSION"),\"ok\":$(json_bool "$blood_ok"),\"path\":$(json_str_or_null "$blood_path"),\"clang\":$(json_str_or_null "$clang_line"),\"pkgCache\":{\"path\":$(json_str_or_null "$cache_dir"),\"locked\":${lock_count},\"cached\":${cached_count}}}"
json="${json},\"env\":{\"appName\":$(json_str "$app_name"),\"appEnv\":$(json_str "$app_env"),\"appUrl\":$(json_str_or_null "$app_url"),\"databasePath\":$(json_str "$db_path"),\"trustForwardedHost\":$(json_bool "$trust"),\"host\":$(json_str "$host"),\"port\":${port}}"
json="${json},\"modules\":[${modules_json}],\"moduleCount\":${module_count},\"modulesSource\":$(json_str_or_null "$modules_source"),\"authEnabled\":$(json_bool "$auth_enabled")"
json="${json},\"routes\":{\"core\":${core_routes},\"modules\":${module_routes},\"total\":${total_routes}}"
json="${json},\"tests\":{\"core\":${test_core},\"modules\":${test_modules},\"total\":${test_total}}"
json="${json},\"auth\":{\"appKey\":{\"source\":$(json_str "$key_source"),\"ok\":$(json_bool "$key_ok"),\"file\":$(json_str_or_null "$key_file_out"),\"mode\":$(json_str_or_null "$key_mode_out")}}"
mail_from_out="$(env_value MAIL_FROM '')"
[ -n "$mail_from_out" ] || mail_from_out="noreply@example.com"
mail_from_name_out="$(env_value MAIL_FROM_NAME '')"
[ -n "$mail_from_name_out" ] || mail_from_name_out="$app_name"
json="${json},\"mail\":{\"module\":$(json_bool "$mail_module"),\"transport\":$(json_str "$mail_transport"),\"available\":$(json_bool "$mail_available"),\"from\":$(json_str "$mail_from_out"),\"fromName\":$(json_str "$mail_from_name_out"),\"resendKeySet\":$(json_bool "$resend_key"),\"devMailbox\":$(json_str_or_null "$dev_mailbox"),\"worker\":{\"command\":\"./target/app work\",\"script\":$(json_str_or_null "$worker_script"),\"scheduled\":$(json_bool "$work_scheduled"),\"modules\":[${worker_modules_json}]}}"
json="${json},\"passkeys\":{\"module\":$(json_bool "$passkeys_module"),\"client\":$(json_str_or_null "$passkeys_client"),\"rpConfigured\":$(json_bool "$rp_configured")}"
json="${json},\"uploads\":{\"module\":$(json_bool "$uploads_module"),\"dir\":$(json_str "$uploads_dir"),\"exists\":$(json_bool "$uploads_exists"),\"writable\":$(json_bool "$uploads_writable")}"
json="${json},\"assets\":[${assets_json}]"
json="${json},\"executable\":{\"exists\":$(json_bool "$exe_exists"),\"bytes\":${exe_bytes},\"stale\":$(json_bool "$exe_stale")}"
json="${json},\"localManager\":{\"available\":$(json_bool "$manager_script"),\"tool\":$(json_bool "$manager_tool"),\"script\":$(json_bool "$manager_script")}}"

printf '%s\n' "$json"
