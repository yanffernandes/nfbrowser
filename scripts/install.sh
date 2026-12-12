#!/bin/bash
set -euo pipefail

# install.sh — Build and install the latest NFBrowser into /Applications
# Usage: ./scripts/install.sh [--launch]

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="NFBrowser.app"
DEST_PATH="/Applications/$APP_NAME"
ENTITLEMENTS="$ROOT_DIR/NFBrowser/Info/NFBrowser-debug.entitlements"

# Stable signing identity: an ad-hoc signature gets a new cdhash on every
# build, so the Keychain ACL for "WebCrypto Master Key" / "Safe Storage"
# stops trusting the app and re-prompts each rebuild. A free Apple
# Development certificate keeps the identity stable across builds.
# NFBROWSER_SIGN_IDENTITY overrides; falls back to ad-hoc ("-").
SIGN_IDENTITY="${NFBROWSER_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="-"
fi

echo "==> Building latest NFBrowser..."
cd "$ROOT_DIR"

"$SCRIPT_DIR/setup-cef.sh"

if command -v xcodegen >/dev/null 2>&1; then
    xcodegen
fi

set -o pipefail && xcodebuild build \
  -scheme NFBrowser \
  -destination "platform=macOS" \
  -configuration Debug \
  -skipPackagePluginValidation \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO | (command -v xcbeautify >/dev/null 2>&1 && xcbeautify || cat)

echo "==> Locating built bundle..."
# Ask Xcode for this checkout's products: other checkouts and worktrees keep their
# own DerivedData folders with older builds.
BUILT_PRODUCTS_DIR=$(xcodebuild -showBuildSettings -scheme NFBrowser -configuration Debug 2>/dev/null \
  | awk -F ' = ' '/ BUILT_PRODUCTS_DIR = / {print $2; exit}')
BUILT_APP="$BUILT_PRODUCTS_DIR/$APP_NAME"

if [[ -z "$BUILT_APP" || ! -d "$BUILT_APP" ]]; then
    echo "Error: Built app not found!"
    exit 1
fi

echo "==> Installing to $DEST_PATH..."
# Quit running instances if any (both new NFBrowser and old NF Browser)
pkill -f "$APP_NAME/Contents/MacOS/NFBrowser" 2>/dev/null || true
pkill -f "NF Browser.app/Contents/MacOS/NF Browser" 2>/dev/null || true
sleep 1

# Remove existing installations
rm -rf "$DEST_PATH"
rm -rf "/Applications/NF Browser.app"
rm -rf "$HOME/Applications/$APP_NAME"
rm -rf "$HOME/Applications/NF Browser.app"

# Copy new bundle
ditto "$BUILT_APP" "$DEST_PATH"

echo "==> Signing with ${SIGN_IDENTITY} and debug entitlements..."
xattr -dr com.apple.quarantine "$DEST_PATH" 2>/dev/null || true

# Inside-out re-sign: embed-cef.sh signs nested code only when Xcode itself
# signs (CODE_SIGNING_ALLOWED=YES), so with the build left ad-hoc/unsigned the
# nested helpers and dylibs must be signed here before the outer bundle.
if [[ -f "$ENTITLEMENTS" ]]; then
    codesign --force --deep --sign "$SIGN_IDENTITY" --entitlements "$ENTITLEMENTS" "$DEST_PATH"
else
    codesign --force --deep --sign "$SIGN_IDENTITY" "$DEST_PATH"
fi

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f -r "$DEST_PATH"
fi
mdimport "$DEST_PATH" 2>/dev/null || true

echo "==> Successfully installed $DEST_PATH"

if [[ "${1:-}" == "--launch" ]]; then
    echo "==> Launching $DEST_PATH..."
    open "$DEST_PATH"
fi
