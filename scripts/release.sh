#!/bin/bash
# Prepare a signed GitHub Releases appcast locally. This never publishes a release.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/_common.sh

[[ $# == 0 ]] || die "Usage: ./scripts/release.sh"
version="$(awk '$1 == "MARKETING_VERSION:" {print $2}' project.yml)"
build="$(awk '$1 == "CURRENT_PROJECT_VERSION:" {print $2}' project.yml)"
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ && "$build" =~ ^[1-9][0-9]*$ ]] ||
    die "Set a stable version and integer build number in project.yml."
name="NFBrowser-$version"
dmg="$PWD/build/$name.dmg"
feed="$PWD/build/appcast.xml"
[[ -f "$dmg" && ! -L "$dmg" ]] || die "Missing $name.dmg. Run ./scripts/build.sh first."
[[ ! -e "$feed" && ! -L "$feed" ]] || die "Move the previous appcast.xml aside first."
load_env TEAM_ID
[[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || die "Invalid Apple team identifier."

# Only sign the exact notarized, mounted product, even if build/ contains other apps.
umask 077
work="$(mktemp -d "$PWD/build/.updates.XXXXXXXX")"
mounted=false
cleanup() {
    if "$mounted"; then
        hdiutil detach "$work/image" -quiet || { echo "Unmount $work/image before cleanup." >&2; return; }
    fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/image" "$work/packages"
cp "$dmg" "$work/packages/$name.dmg"
package="$work/packages/$name.dmg"
xcrun stapler validate "$package"
requirement="anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$TEAM_ID\""
codesign --verify --strict -R="$requirement" "$package"
hdiutil attach "$package" -mountpoint "$work/image" -readonly -nobrowse -noautoopen -quiet
mounted=true
app="$work/image/NFBrowser.app"
[[ -d "$app" && ! -L "$app" ]] || die "Disk image does not contain NFBrowser.app."
codesign --verify --strict --deep -R="identifier \"org.nflab.browser\" and $requirement" "$app"
info="$app/Contents/Info.plist"
load_update_signer
expect_property() {
    [[ "$(plutil -extract "$1" raw "$info")" == "$2" ]] || die "Unexpected $1 in disk image."
}
repo="https://github.com/yanffernandes/nfbrowser/releases"
expect_property CFBundleIdentifier org.nflab.browser
expect_property CFBundleShortVersionString "$version"
expect_property CFBundleVersion "$build"
expect_property SUFeedURL "$repo/latest/download/appcast.xml"
expect_property SUPublicEDKey "$NF_UPDATE_PUBLIC_KEY"
expect_property SURequireSignedFeed true
expect_property SUSignedFeedFailureExpirationInterval 0
expect_property SUVerifyUpdateBeforeExtraction true
minimum="$(plutil -extract LSMinimumSystemVersion raw "$info")"
architecture="$(lipo -archs "$app/Contents/MacOS/NFBrowser")"
hdiutil detach "$work/image" -quiet
mounted=false

if [[ -f "build/$name.txt" ]]; then
    cp "build/$name.txt" "$work/packages/$name.txt"
fi
"$SPARKLE_BIN/generate_appcast" --account "$SPARKLE_ACCOUNT" \
    --maximum-deltas 0 --download-url-prefix "$repo/download/v$version/" --embed-release-notes \
    -o "$work/appcast.xml" "$work/packages"
"$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$work/appcast.xml"
signature="$(python3 - "$work/appcast.xml" "$repo/download/v$version/$name.dmg" "$build" "$version" "$package" "$minimum" "$architecture" <<'PY'
import os, sys, xml.etree.ElementTree as ET

path, url, build, version, archive, minimum, arch = sys.argv[1:]
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
items = ET.parse(path).findall("./channel/item")
if len(items) != 1:
    raise SystemExit("Expected one stable release.")
item = items[0]
enclosure = item.find("enclosure")
if (item.findtext(ns + "version") != build or item.findtext(ns + "shortVersionString") != version
        or item.findtext(ns + "minimumSystemVersion") != minimum
        or (arch == "arm64" and item.findtext(ns + "hardwareRequirements") != "arm64")
        or enclosure is None or enclosure.get("url") != url or not enclosure.get(ns + "edSignature")
        or int(enclosure.get("length", "-1")) != os.path.getsize(archive)):
    raise SystemExit("The signed feed does not match the release.")
print(enclosure.get(ns + "edSignature"))
PY
)"
"$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$package" "$signature"
cmp "$package" "$dmg"
mv "$work/appcast.xml" "$feed"
green "Ready for a stable release tagged v$version. Review build/appcast.xml and build/$name.dmg together."
