#!/bin/bash
# Local development install. The test and CI commands never call this script.
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
    ""|--launch) ;;
    *) echo "Usage: $0 [--launch]" >&2; exit 2 ;;
esac

app_name=NFBrowser.app
applications="${NFBROWSER_APPLICATIONS_DIR:-/Applications}"
destination="$applications/$app_name"
backup_root="$HOME/Library/Application Support/NFBrowser Backups"
export NFBROWSER_DERIVED_DATA="$PWD/.build/Install"
product="$NFBROWSER_DERIVED_DATA/Build/Products/Debug/$app_name"

check_destination() {
    if [[ -L "$destination" ]] || { [[ -e "$destination" ]] &&
        [[ "$(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null)" != org.nflab.browser ]]; }; then
        echo "Refusing to replace an unrelated bundle or symlink at $destination" >&2
        exit 1
    fi
    if [[ -d "$destination" ]] && pgrep -x NFBrowser >/dev/null; then
        echo "Quit NFBrowser normally before updating it. No app files have changed." >&2
        exit 1
    fi
}

check_destination
./scripts/xcbuild-debug.sh
test -x "$product/Contents/MacOS/NFBrowser"
test ! -d "$product/Contents/PlugIns/NFBrowserTests.xctest"
test "$(plutil -extract CFBundleIdentifier raw "$product/Contents/Info.plist")" = org.nflab.browser

# Prefer a stable development identity so Keychain prompts do not recur on every build.
identity="${NFBROWSER_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ && !seen++ { print $2 }')"
fi
staging="$(mktemp -d "$applications/.nfbrowser-install.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto "$product" "$staging/$app_name"
codesign --force --deep --sign "${identity:--}" --entitlements NFBrowser/Info/NFBrowser-debug.entitlements "$staging/$app_name"
codesign --verify --deep --strict "$staging/$app_name"

check_destination
backup=""
if [[ -d "$destination" ]]; then
    mkdir -p "$backup_root"
    backup="$(mktemp -d "$backup_root/Before-update.XXXXXXXX")/$app_name.previous"
    mv "$destination" "$backup"
    echo "Previous app saved at $backup"
fi
if ! mv "$staging/$app_name" "$destination"; then
    if [[ -n "$backup" && ! -e "$destination" ]]; then mv "$backup" "$destination"; fi
    exit 1
fi

register="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$register" && "$applications" == /Applications ]]; then "$register" -f "$destination"; fi
echo "Installed $destination"
if [[ "${1:-}" == --launch ]]; then open "$destination"; fi
