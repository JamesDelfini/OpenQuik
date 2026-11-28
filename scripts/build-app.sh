#!/usr/bin/env bash
set -euo pipefail

# Centralized bundle metadata (keep aligned with OpenQuikCore/Models/AppBranding.swift)
APP_DISPLAY_NAME="OpenQuik"
APP_BUNDLE_NAME="OpenQuik"
BUNDLE_IDENTIFIER="com.jamesdelfini.OpenQuik"
EXECUTABLE_NAME="OpenQuikApp"
APP_VERSION="2.0.0"
APP_BUILD="3"
MIN_MACOS_VERSION="14.2"

CONFIGURATION="release"
if [[ "${1:-}" == "--debug" ]]; then
    CONFIGURATION="debug"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${BUILD_DIR:-${REPO_ROOT}/dist}"
APP_BUNDLE="${OUT_DIR}/${APP_BUNDLE_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cd "${REPO_ROOT}"

echo "==> Building ${APP_DISPLAY_NAME} (${CONFIGURATION})..."
WORKTREE_ID="$(basename "${REPO_ROOT}")"
SWIFT_BUILD_ARGS=(-c "${CONFIGURATION}" --product "${EXECUTABLE_NAME}")
if [[ "${SWIFT_DISABLE_SANDBOX:-0}" == "1" ]] || ! mkdir -p "${HOME}/Library/org.swift.swiftpm/cache" 2>/dev/null; then
    export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/openquik-${WORKTREE_ID}-clang}"
    export SWIFT_MODULECACHE_PATH="${SWIFT_MODULECACHE_PATH:-/tmp/openquik-${WORKTREE_ID}-swift}"
    export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-${SWIFT_MODULECACHE_PATH}}"
    SWIFT_BUILD_ARGS+=(--disable-sandbox -Xswiftc -module-cache-path -Xswiftc "${SWIFT_MODULECACHE_PATH}")
fi
if [[ -n "${SWIFT_BUILD_EXTRA_FLAGS:-}" ]]; then
    # shellcheck disable=SC2206
    EXTRA_FLAGS=(${SWIFT_BUILD_EXTRA_FLAGS})
    SWIFT_BUILD_ARGS+=("${EXTRA_FLAGS[@]}")
fi

swift build "${SWIFT_BUILD_ARGS[@]}"

BIN_DIR="$(swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)"
BUILT_BINARY="${BIN_DIR}/${EXECUTABLE_NAME}"

if [[ ! -x "${BUILT_BINARY}" ]]; then
    echo "error: expected built binary at ${BUILT_BINARY}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BUILT_BINARY}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"

printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_DISPLAY_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_IDENTIFIER}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS_VERSION}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAudioCaptureUsageDescription</key>
    <string>${APP_DISPLAY_NAME} captures system audio to synchronize your LED strip lighting with music and sound playing on your Mac.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>${APP_DISPLAY_NAME} uses your Mac microphone when you choose Microphone as the Music Sync audio source.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>${APP_DISPLAY_NAME} captures your selected display at low resolution (128x72) to synchronize your LED strip with on-screen colors.</string>
</dict>
</plist>
EOF

plutil -lint "${CONTENTS_DIR}/Info.plist" >/dev/null

# Select signing identity: explicit env override > persistent local cert > ad-hoc fallback
SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "${SIGN_IDENTITY}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/^[[:space:]]*[0-9]+\)/ { print $2; exit }' || true)"
fi

if [[ -n "${SIGN_IDENTITY}" ]]; then
    echo "==> Signing ${APP_BUNDLE} with identity ${SIGN_IDENTITY}..."
    codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
else
    echo "warning: no persistent code-signing identity found; falling back to ad-hoc signing (-)." >&2
    echo "warning: ad-hoc signatures change across rebuilds, which may require re-granting macOS Screen & System Audio Recording permissions." >&2
    echo "warning: set CODESIGN_IDENTITY or create a local self-signed Code Signing certificate in Keychain Access to retain TCC permissions." >&2
    codesign --force --deep --sign - "${APP_BUNDLE}"
fi

echo "==> Verifying code signature..."
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "==> Successfully built and signed: ${APP_BUNDLE}"
