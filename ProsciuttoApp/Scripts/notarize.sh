#!/bin/zsh
#
# notarize.sh: Sign dist/Prosciutto.app with a Developer ID certificate,
# notarize it with Apple, staple the ticket, and produce a distributable zip.
#
# Usage: zsh ProsciuttoApp/Scripts/notarize.sh [--dry-run]
#   PROSCIUTTO_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)"
#   PROSCIUTTO_NOTARY_PROFILE=atmo-notary
set -euo pipefail

DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP_DIR="${REPO_ROOT}/ProsciuttoApp"
APP="${REPO_ROOT}/dist/Prosciutto.app"
ENTITLEMENTS="${APP_DIR}/Support/Prosciutto.entitlements"
IDENTITY="${PROSCIUTTO_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1 || true)}"
NOTARY_PROFILE="${PROSCIUTTO_NOTARY_PROFILE:-atmo-notary}"

if (( DRY_RUN )); then
    echo "[dry-run] Would sign ${APP} with identity '${IDENTITY:-<unset>}' and submit to notarytool profile '${NOTARY_PROFILE}'"
    exit 0
fi

[[ -d "$APP" ]] || { echo "error: ${APP} missing; run Scripts/bundle.sh first" >&2; exit 1; }
[[ -n "$IDENTITY" ]] || { echo "error: set PROSCIUTTO_SIGN_IDENTITY to your Developer ID Application identity" >&2; exit 1; }
security find-identity -v -p codesigning | grep -q "$IDENTITY" || { echo "error: identity not in keychain: ${IDENTITY}" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${APP}/Contents/Info.plist")"
ZIP="${REPO_ROOT}/dist/Prosciutto-${VERSION}.zip"

echo "==> Signing inside-out"
SF="${APP}/Contents/Frameworks/Sparkle.framework"
if [[ -d "$SF" ]]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SF/Versions/B/Autoupdate"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SF/Versions/B/Updater.app"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" --preserve-metadata=entitlements "$SF/Versions/B/XPCServices/Installer.xpc"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" --preserve-metadata=entitlements "$SF/Versions/B/XPCServices/Downloader.xpc"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SF"
fi
codesign --force --options runtime --timestamp --sign "$IDENTITY" --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Notarizing"
xattr -cr "$APP"
rm -f "$ZIP"
COPYFILE_DISABLE=1 ditto -c -k --keepParent --norsrc "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
xattr -cr "$APP"
rm -f "$ZIP"
COPYFILE_DISABLE=1 ditto -c -k --keepParent --norsrc "$APP" "$ZIP"
spctl --assess --type execute --verbose=2 "$APP"

echo "✓ ${ZIP}"
