#!/usr/bin/env bash
# Starter-local module manager. No private catalog, no Bun, no network.
# Runs tools/modules.blood through the starter's existing Blood 0.0.30 toolchain.
# Usage: ./scripts/modules.sh help
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./common.sh
source "${SCRIPT_DIR}/common.sh"

require_blood
cd "$ROOT"
# Deliberately no compiler lock: `blood run` of this std-only tool is a cached
# run (warm: ~0.5s, ~11 MB RSS), not a heavy app compile, and report.sh /
# preflight.sh call this script and must stay fast while a build is running.
exec "$BLOOD_BIN" run tools/modules.blood -- "$@"
