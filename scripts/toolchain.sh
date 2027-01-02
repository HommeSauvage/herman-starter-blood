#!/usr/bin/env bash
# Check or install the pinned Blood 0.0.30 toolchain for this starter.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
. "${SCRIPT_DIR}/common.sh"

# SHA-256 values from the Blood v0.0.30 SHA256SUMS.txt release asset.
# Keep in sync with the Dockerfile's Linux download table.
PINNED_MACOS_ARM64_SHA="302e8fa1c7cdf15822870f8c4577eb7fd1f4796f06beedba6f545f2ac55007ed"
PINNED_LINUX_X64_SHA="634709a5df3dcea0b6922ad6d48c426cfe92987f1457c4a13e678ab4915cf1ab"
PINNED_LINUX_ARM64_SHA="db755c912a1de54152ba1cb7bebcc0cf7266356416df4f29e650df3bae96a387"

PLATFORM_ASSET=""
PLATFORM_SHA=""
INSTALL_STAGING=""

usage() {
    cat <<'EOF'
Usage: scripts/toolchain.sh [check|install] [options]

Check for, or install, the pinned Blood 0.0.30 compiler. `check` is the default.

Commands:
  check [--require-wasm]     Verify blood 0.0.30 and a supported clang (or
                             BLOOD_CC): Clang 18+ or Apple Clang 17+ on
                             non-Windows AArch64, Clang 16+ elsewhere; on
                             Linux also verify ld.lld for --lto builds.
                             Reports wasm-ld (optional for native builds);
                             fails when --require-wasm is set or when
                             BLOOD_WASM_LD is set but not executable.
  install [--archive FILE]   Reuse an available blood 0.0.30, otherwise
                             download the pinned release for this OS/arch,
                             verify its SHA-256, and install it under
                             $HERMAN_BLOOD_HOME/toolchains/v0.0.30.
                             Existing installs are never overwritten.

Resolution order for blood:
  1. BLOOD_BIN (explicit binary path)
  2. HERMAN_BLOOD_TOOLCHAIN_DIR (default: the CONTRACT.txt local toolchain)
  3. $HERMAN_BLOOD_HOME/toolchains/v0.0.30/blood, then $HERMAN_BLOOD_HOME/bin/blood
  4. blood on PATH (must report 0.0.30)

Environment:
  HERMAN_BLOOD_HOME        toolchain root (default: $HOME/.blood)
  HERMAN_BLOOD_ARCHIVE     local .tar.gz to install instead of downloading
  BLOOD_CC                 C compiler for native builds (default: clang; must
                           meet the Blood 0.0.30 compiler floor for this host)
  BLOOD_WASM_LD            wasm-ld path for optional WASM builds
  BLOOD_PKG_CACHE          dependency cache (defaults to the contract cache
                           when it exists)
EOF
}

sha256_file() {
    local file="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$file" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$file" | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$file" | awk '{print $NF}'
    else
        die "no SHA-256 tool found (need sha256sum, shasum, or openssl)"
    fi
}

set_platform_asset() {
    local key
    key="$(uname -s)-$(uname -m)"
    case "$key" in
        Darwin-arm64)
            PLATFORM_ASSET="blood-${BLOOD_VERSION}-macos-arm64.tar.gz"
            PLATFORM_SHA="$PINNED_MACOS_ARM64_SHA"
            ;;
        Linux-x86_64|Linux-amd64)
            PLATFORM_ASSET="blood-${BLOOD_VERSION}-linux-x86_64.tar.gz"
            PLATFORM_SHA="$PINNED_LINUX_X64_SHA"
            ;;
        Linux-aarch64|Linux-arm64)
            PLATFORM_ASSET="blood-${BLOOD_VERSION}-linux-arm64.tar.gz"
            PLATFORM_SHA="$PINNED_LINUX_ARM64_SHA"
            ;;
        *)
            die "no pinned Blood ${BLOOD_VERSION} build for ${key} (supported: macOS arm64, Linux x86_64, Linux arm64)"
            ;;
    esac
}

cleanup_staging() {
    if [ -n "${INSTALL_STAGING}" ] && [ -d "${INSTALL_STAGING}" ]; then
        rm -rf -- "${INSTALL_STAGING}"
    fi
}

cmd_check() {
    local require_wasm=0
    while [ $# -gt 0 ]; do
        case "$1" in
            --require-wasm) require_wasm=1 ;;
            -h|--help) usage; return 0 ;;
            *) die "unknown check option: $1" ;;
        esac
        shift
    done

    require_blood
    printf 'blood: %s (%s)\n' "$(blood_version_line "$BLOOD_BIN")" "$BLOOD_BIN"

    local cc_name="${BLOOD_CC:-clang}" cc_path cc_line cc_reason
    if ! cc_path="$(resolve_command "$cc_name")"; then
        die "C compiler '${cc_name}' not found; install clang (Linux: apt-get install clang lld libc6-dev) or set BLOOD_CC"
    fi
    cc_line="$("$cc_path" --version 2>/dev/null || true)"
    cc_line="${cc_line%%$'\n'*}"
    printf 'clang: %s (%s)\n' "$cc_line" "$cc_path"
    if ! cc_reason="$(check_clang_floor "$cc_path")"; then
        die "clang: ${cc_reason}"
    fi
    printf 'clang floor: %s (%s)\n' "$(clang_floor_label)" "$(uname -s)-$(uname -m)"

    if [ "$(uname -s)" = "Linux" ]; then
        local lld_path
        if ! lld_path="$(resolve_command ld.lld)"; then
            die "ld.lld not found (required for --lto builds on Linux; install lld)"
        fi
        printf 'lld: %s\n' "$lld_path"
    fi

    local wasm_ld=""
    if wasm_ld="$(find_wasm_ld 2>/dev/null)"; then
        printf 'wasm-ld: %s (optional; WASM targets only)\n' "$wasm_ld"
    elif [ -n "${BLOOD_WASM_LD:-}" ]; then
        die "BLOOD_WASM_LD is set but not executable: ${BLOOD_WASM_LD}"
    elif [ "$require_wasm" = "1" ]; then
        die "wasm-ld not found; install wasm-ld or set BLOOD_WASM_LD"
    else
        printf 'wasm-ld: not found (optional; set BLOOD_WASM_LD when building WASM)\n'
    fi

    printf 'toolchain ok\n'
}

cmd_install() {
    local archive_override="${HERMAN_BLOOD_ARCHIVE:-}"
    while [ $# -gt 0 ]; do
        case "$1" in
            --archive)
                [ $# -ge 2 ] || die "--archive requires a file path"
                archive_override="$2"
                shift 2
                continue
                ;;
            -h|--help) usage; return 0 ;;
            *) die "unknown install option: $1" ;;
        esac
        shift
    done

    configure_toolchain_env || true
    if [ -n "${BLOOD_BIN:-}" ] && [ -x "$BLOOD_BIN" ] && blood_version_matches "$BLOOD_BIN"; then
        log "Blood ${BLOOD_VERSION} is already available at ${BLOOD_BIN}"
        return 0
    fi

    local target_dir="${HERMAN_BLOOD_HOME}/toolchains/v${BLOOD_VERSION}"
    if [ -x "${target_dir}/blood" ] && blood_version_matches "${target_dir}/blood"; then
        log "Blood ${BLOOD_VERSION} is already installed at ${target_dir}"
        return 0
    fi
    if [ -e "$target_dir" ]; then
        die "refusing to overwrite existing ${target_dir}; move it aside and rerun"
    fi

    set_platform_asset
    command -v tar >/dev/null 2>&1 || die "tar is required to install Blood"

    mkdir -p "${HERMAN_BLOOD_HOME}/toolchains"
    INSTALL_STAGING="$(mktemp -d "${HERMAN_BLOOD_HOME}/.staging-blood-${BLOOD_VERSION}.XXXXXX")"
    trap cleanup_staging EXIT

    local archive
    if [ -n "$archive_override" ]; then
        [ -f "$archive_override" ] || die "archive not found: ${archive_override}"
        archive="$archive_override"
        log "using local archive ${archive}"
    else
        command -v curl >/dev/null 2>&1 || die "curl is required to download Blood ${BLOOD_VERSION} (or pass --archive FILE)"
        archive="${INSTALL_STAGING}/${PLATFORM_ASSET}"
        local url downloaded=0
        for url in \
            "https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/${PLATFORM_ASSET}" \
            "https://anoma.ly/release/blood/files/${PLATFORM_SHA}/${PLATFORM_ASSET}"; do
            log "downloading ${url}"
            if curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 -o "$archive" "$url"; then
                downloaded=1
                break
            fi
        done
        [ "$downloaded" = "1" ] || die "failed to download Blood ${BLOOD_VERSION} (${PLATFORM_ASSET})"
    fi

    local actual
    actual="$(sha256_file "$archive")"
    if [ "$actual" != "$PLATFORM_SHA" ]; then
        die "SHA-256 mismatch for $(basename "$archive"): expected ${PLATFORM_SHA}, got ${actual}"
    fi
    log "verified SHA-256 ${PLATFORM_SHA}"

    mkdir -p "${INSTALL_STAGING}/toolchain"
    tar -xzf "$archive" -C "${INSTALL_STAGING}/toolchain"
    [ -x "${INSTALL_STAGING}/toolchain/blood" ] || die "archive did not contain an executable blood binary"
    if ! blood_version_matches "${INSTALL_STAGING}/toolchain/blood"; then
        die "archive compiler reports $(blood_version_line "${INSTALL_STAGING}/toolchain/blood"), expected blood ${BLOOD_VERSION}"
    fi

    if [ -e "$target_dir" ]; then
        die "refusing to overwrite existing ${target_dir}"
    fi
    mv "${INSTALL_STAGING}/toolchain" "$target_dir"
    cleanup_staging
    trap - EXIT

    log "installed Blood ${BLOOD_VERSION} at ${target_dir}"
    log "scripts find it automatically via HERMAN_BLOOD_HOME=${HERMAN_BLOOD_HOME}"
    log "for a shell: export PATH=\"${target_dir}:\$PATH\" BLOOD_TOOLCHAIN=local"
}

case "${1:-check}" in
    check|status)
        shift || true
        cmd_check "$@"
        ;;
    install)
        shift || true
        cmd_install "$@"
        ;;
    -h|--help|help)
        usage
        ;;
    *)
        die "unknown command: $1 (try: check, install)"
        ;;
esac
