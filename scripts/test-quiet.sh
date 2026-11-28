#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKTREE_ID="$(basename "${REPO_ROOT}")"

SWIFT_TEST_ARGS=()
if [[ "${SWIFT_DISABLE_SANDBOX:-0}" == "1" ]] || ! mkdir -p "${HOME}/Library/org.swift.swiftpm/cache" 2>/dev/null; then
    export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/openquik-${WORKTREE_ID}-clang}"
    export SWIFT_MODULECACHE_PATH="${SWIFT_MODULECACHE_PATH:-/tmp/openquik-${WORKTREE_ID}-swift}"
    export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-${SWIFT_MODULECACHE_PATH}}"
    SWIFT_TEST_ARGS+=(--disable-sandbox -Xswiftc -module-cache-path -Xswiftc "${SWIFT_MODULECACHE_PATH}")
fi

LOG_FILE="$(mktemp "/tmp/openquik-test-${WORKTREE_ID}.XXXXXX")"
trap 'rm -f "${LOG_FILE}"' EXIT

set +e
swift test ${SWIFT_TEST_ARGS[@]+"${SWIFT_TEST_ARGS[@]}"} "$@" >"${LOG_FILE}" 2>&1
STATUS=$?
set -e

if [[ "${STATUS}" -ne 0 ]]; then
    cat "${LOG_FILE}"
    exit "${STATUS}"
fi

grep -E "^(Build complete!|Test Suite '.*' passed|	 Executed [0-9]+ test|✔ Test run)" "${LOG_FILE}" || cat "${LOG_FILE}"
