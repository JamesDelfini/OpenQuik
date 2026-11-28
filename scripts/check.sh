#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"

echo "==> Running mechanical invariant checks..."

# 1. No leftover temporary debug instrumentation
if grep -rn "\[DEBUG-" Sources/ Tests/; then
    echo "error: leftover [DEBUG-...] instrumentation found in Sources/ or Tests/" >&2
    exit 1
fi

# 2. No leftover placeholder stub files
PLACEHOLDERS="$(find Sources/ -name 'Placeholder*.swift' 2>/dev/null || true)"
if [[ -n "${PLACEHOLDERS}" ]]; then
    echo "error: leftover placeholder file(s) found:" >&2
    echo "${PLACEHOLDERS}" >&2
    exit 1
fi

# 3. Single branding source of truth (AppBranding.swift <-> scripts/build-app.sh)
HARDCODED_BUNDLE="$(grep -rnE "com\.jamesdelfini\.(OpenQuik|OpenDXRemastered)" Sources/ | grep -v "Sources/OpenQuikCore/Models/AppBranding.swift" || true)"
if [[ -n "${HARDCODED_BUNDLE}" ]]; then
    echo "error: hardcoded bundle identifier found outside AppBranding.swift (use AppBranding.bundleIdentifier):" >&2
    echo "${HARDCODED_BUNDLE}" >&2
    exit 1
fi

SWIFT_DISPLAY_NAME="$(sed -n 's/.*let displayName = "\(.*\)"/\1/p' Sources/OpenQuikCore/Models/AppBranding.swift | head -n 1)"
SWIFT_BUNDLE_ID="$(sed -n 's/.*let bundleIdentifier = "\(.*\)"/\1/p' Sources/OpenQuikCore/Models/AppBranding.swift | head -n 1)"
SCRIPT_DISPLAY_NAME="$(sed -n 's/^APP_DISPLAY_NAME="\(.*\)"/\1/p' scripts/build-app.sh | head -n 1)"
SCRIPT_BUNDLE_ID="$(sed -n 's/^BUNDLE_IDENTIFIER="\(.*\)"/\1/p' scripts/build-app.sh | head -n 1)"

if [[ -z "${SWIFT_DISPLAY_NAME}" || "${SWIFT_DISPLAY_NAME}" != "${SCRIPT_DISPLAY_NAME}" ]]; then
    echo "error: display name mismatch: AppBranding.swift='${SWIFT_DISPLAY_NAME}' vs scripts/build-app.sh='${SCRIPT_DISPLAY_NAME}'" >&2
    exit 1
fi
if [[ -z "${SWIFT_BUNDLE_ID}" || "${SWIFT_BUNDLE_ID}" != "${SCRIPT_BUNDLE_ID}" ]]; then
    echo "error: bundle identifier mismatch: AppBranding.swift='${SWIFT_BUNDLE_ID}' vs scripts/build-app.sh='${SCRIPT_BUNDLE_ID}'" >&2
    exit 1
fi

# 4. Single outbound USB write choke point in OpenQuikCore (must go through OpenQuikSession.sendWireFrame)
STRAY_TRANSPORT_WRITES="$(grep -rn "controllerTransport\.send\(HIDOutputReport\|SerialBytes\)(" Sources/OpenQuikCore/ | grep -v "Sources/OpenQuikCore/Session/OpenQuikSession.swift" || true)"
if [[ -n "${STRAY_TRANSPORT_WRITES}" ]]; then
    echo "error: direct controllerTransport.send* call found outside OpenQuikSession.swift (route through sendWireFrame + write gate):" >&2
    echo "${STRAY_TRANSPORT_WRITES}" >&2
    exit 1
fi

# 5. OpenQuikCore must remain platform-independent (no UI or hardware framework imports)
BANNED_CORE_IMPORTS="$(grep -rnE '^[[:space:]]*import[[:space:]]+(AppKit|SwiftUI|IOKit|ScreenCaptureKit|CoreAudio)\b' Sources/OpenQuikCore/ || true)"
if [[ -n "${BANNED_CORE_IMPORTS}" ]]; then
    echo "error: platform/UI framework import found in Sources/OpenQuikCore/ (route through PlatformEnvironment):" >&2
    echo "${BANNED_CORE_IMPORTS}" >&2
    exit 1
fi

# 6. Swift 6.0 CI parity: async closure parameters on @MainActor session helpers must be annotated @MainActor or @Sendable
UNANNOTATED_ASYNC_CLOSURES="$(grep -rnE 'func [A-Za-z0-9_]+.*:[[:space:]]*\(\)[[:space:]]*async\b' Sources/OpenQuikCore/Session/ || true)"
if [[ -n "${UNANNOTATED_ASYNC_CLOSURES}" ]]; then
    echo "error: unannotated '() async' closure parameter in Sources/OpenQuikCore/Session/ (annotate with @MainActor or @Sendable for Swift 6.0 CI):" >&2
    echo "${UNANNOTATED_ASYNC_CLOSURES}" >&2
    exit 1
fi

echo "==> Mechanical invariant checks passed."

# 7. Run SwiftPM build + full test suite (auto-handle restricted sandboxes)
WORKTREE_ID="$(basename "${REPO_ROOT}")"
SWIFT_TEST_ARGS=()
if [[ "${SWIFT_DISABLE_SANDBOX:-0}" == "1" ]] || ! mkdir -p "${HOME}/Library/org.swift.swiftpm/cache" 2>/dev/null; then
    export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/openquik-${WORKTREE_ID}-clang}"
    export SWIFT_MODULECACHE_PATH="${SWIFT_MODULECACHE_PATH:-/tmp/openquik-${WORKTREE_ID}-swift}"
    export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-${SWIFT_MODULECACHE_PATH}}"
    SWIFT_TEST_ARGS+=(--disable-sandbox -Xswiftc -module-cache-path -Xswiftc "${SWIFT_MODULECACHE_PATH}")
fi

echo "==> Running swift test (-warnings-as-errors)..."
swift test ${SWIFT_TEST_ARGS[@]+"${SWIFT_TEST_ARGS[@]}"} -Xswiftc -warnings-as-errors

echo "==> All checks passed."
