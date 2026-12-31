#!/bin/zsh
#
# bundle.sh: Build Prosciutto in release mode and assemble dist/Prosciutto.app
# with Sparkle.framework, AppIcon.icns, Info.plist, and code signature.
#
# Usage: zsh ProsciuttoApp/Scripts/bundle.sh
#   APP_VERSION=x.y.z                  override the version stamped into Info.plist
#   PROSCIUTTO_SIGN_IDENTITY="…"       Developer ID Application identity (default: first in keychain, or ad-hoc "-")
#   SPARKLE_FEED_URL="…"               Sparkle appcast URL (optional)
#   SPARKLE_ED_PUBLIC_KEY="…"          Sparkle EdDSA public key (optional)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP_DIR="${REPO_ROOT}/ProsciuttoApp"
DIST_DIR="${REPO_ROOT}/dist"
APP_BUNDLE="${DIST_DIR}/Prosciutto.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RESOURCES_DIR="${CONTENTS}/Resources"
FRAMEWORKS_DIR="${CONTENTS}/Frameworks"

cd "$REPO_ROOT"

if [[ ! -f "${APP_DIR}/Sources/Prosciutto/Resources/AppIcon.icns" ]]; then
    echo "==> Generating AppIcon.icns"
    xcrun swift "${APP_DIR}/Scripts/generate_icon.swift"
fi

echo "==> Building Prosciutto (release)"
xcrun swift build -c release --package-path "$APP_DIR" --product Prosciutto
BIN_PATH="$(xcrun swift build -c release --package-path "$APP_DIR" --show-bin-path)"

echo "==> Assembling bundle at ${APP_BUNDLE}"
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$FRAMEWORKS_DIR"

cp "${BIN_PATH}/Prosciutto" "${MACOS_DIR}/Prosciutto"
chmod +x "${MACOS_DIR}/Prosciutto"

# Embed Sparkle.framework (linked via @executable_path/../Frameworks)
SPARKLE_FRAMEWORK=$(find "${APP_DIR}/.build" -type d -name "Sparkle.framework" -path "*artifacts*" -not -path "*dSYM*" 2>/dev/null | head -1)
if [[ -z "$SPARKLE_FRAMEWORK" ]]; then
    echo "error: Sparkle.framework not found under ProsciuttoApp/.build" >&2
    exit 1
fi
ditto "$SPARKLE_FRAMEWORK" "${FRAMEWORKS_DIR}/Sparkle.framework"

# SwiftPM resource bundle + flat AppIcon.icns for CFBundleIconFile
if [[ -d "${BIN_PATH}/Prosciutto_Prosciutto.bundle" ]]; then
    ditto "${BIN_PATH}/Prosciutto_Prosciutto.bundle" "${RESOURCES_DIR}/Prosciutto_Prosciutto.bundle"
fi
cp "${APP_DIR}/Sources/Prosciutto/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"

cp "${APP_DIR}/Support/Info.plist" "${CONTENTS}/Info.plist"
VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "${APP_DIR}/VERSION")}"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "${CONTENTS}/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${VERSION}" "${CONTENTS}/Info.plist"

# Optional preconfigured Google Desktop OAuth credentials (loaded from env or ProsciuttoApp/.env.oauth)
if [[ -z "${GOOGLE_CLIENT_ID:-}" && -f "${APP_DIR}/.env.oauth" ]]; then
    set -a
    source "${APP_DIR}/.env.oauth"
    set +a
elif [[ -z "${GOOGLE_CLIENT_ID:-}" && -f "${REPO_ROOT}/.env" ]]; then
    set -a
    source "${REPO_ROOT}/.env"
    set +a
fi

if [[ -n "${GOOGLE_CLIENT_ID:-}" ]]; then
    echo "==> Embedding preconfigured Google Desktop OAuth Client ID"
    /usr/libexec/PlistBuddy -c "Delete :ProsciuttoGoogleClientID" "${CONTENTS}/Info.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :ProsciuttoGoogleClientID string ${GOOGLE_CLIENT_ID}" "${CONTENTS}/Info.plist"
fi
if [[ -n "${GOOGLE_CLIENT_SECRET:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Delete :ProsciuttoGoogleClientSecret" "${CONTENTS}/Info.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :ProsciuttoGoogleClientSecret string ${GOOGLE_CLIENT_SECRET}" "${CONTENTS}/Info.plist"
fi

if [[ -n "${SPARKLE_FEED_URL:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Delete :SUFeedURL" "${CONTENTS}/Info.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :SUFeedURL string ${SPARKLE_FEED_URL}" "${CONTENTS}/Info.plist"
fi
if [[ -n "${SPARKLE_ED_PUBLIC_KEY:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Delete :SUPublicEDKey" "${CONTENTS}/Info.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string ${SPARKLE_ED_PUBLIC_KEY}" "${CONTENTS}/Info.plist"
fi

echo "APPL????" > "${CONTENTS}/PkgInfo"

# Code signing (Developer ID if available, otherwise ad-hoc)
IDENTITY="${PROSCIUTTO_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1 || true)}"
ENTITLEMENTS="${APP_DIR}/Support/Prosciutto.entitlements"

if [[ -n "$IDENTITY" ]]; then
    echo "==> Signing with ${IDENTITY}"
    SF="${FRAMEWORKS_DIR}/Sparkle.framework"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SF/Versions/B/Autoupdate"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SF/Versions/B/Updater.app"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" --preserve-metadata=entitlements "$SF/Versions/B/XPCServices/Installer.xpc"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" --preserve-metadata=entitlements "$SF/Versions/B/XPCServices/Downloader.xpc"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SF"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" --entitlements "$ENTITLEMENTS" "$APP_BUNDLE"
else
    echo "==> Signing ad-hoc (no Developer ID Application identity in keychain)"
    codesign --force --deep --sign - --entitlements "$ENTITLEMENTS" "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"
echo "✓ Built ${APP_BUNDLE} (v${VERSION})"
