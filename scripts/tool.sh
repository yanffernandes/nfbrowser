#!/bin/bash
# Use the reviewed macOS release on the PATH or install a verified copy for this checkout.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tool="$1"
shift
case "$tool" in
    xcodegen)
        version=2.44.1
        project=yonaskolb/XcodeGen
        archive=xcodegen.zip
        entry=xcodegen/bin/xcodegen
        digest=a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73
        version_flag=--version
        ;;
    swiftformat)
        version=0.63.1
        project=nicklockwood/SwiftFormat
        archive=swiftformat.zip
        entry=swiftformat
        digest=385ef1a263ba28685157b98c5536b9c9105e124518f28b7ef8a2bee4b167eaeb
        version_flag=--version
        ;;
    swiftlint)
        version=0.65.1
        project=realm/SwiftLint
        archive=portable_swiftlint.zip
        entry=swiftlint
        digest=c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0
        version_flag=version
        ;;
    *) echo "Usage: $0 {xcodegen|swiftformat|swiftlint} [args...]" >&2; exit 2 ;;
esac

matches_version() {
    [[ "$("$1" "$version_flag" 2>/dev/null | awk 'NR == 1 {print $NF}')" == "$version" ]]
}
if command -v "$tool" >/dev/null && matches_version "$tool"; then
    exec "$tool" "$@"
fi

cache="$root/.build/tools"
install="$cache/$tool-$version"
if [[ ! -x "$install/$entry" ]]; then
    mkdir -p "$cache"
    tmp="$(mktemp -d "$cache/.download.XXXXXXXX")"
    trap 'rm -rf "$tmp"' EXIT
    echo "Downloading $tool $version for this checkout" >&2
    curl --fail --silent --show-error --location --retry 3 --proto '=https' \
        "https://github.com/$project/releases/download/$version/$archive" -o "$tmp/$archive"
    (cd "$tmp" && printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c - >&2)
    ditto -x -k "$tmp/$archive" "$tmp/unpacked"
    test -x "$tmp/unpacked/$entry"
    mv "$tmp/unpacked" "$install"
    rm -rf "$tmp"
    trap - EXIT
fi
matches_version "$install/$entry" || { echo "Unexpected $tool version in $install" >&2; exit 1; }
exec "$install/$entry" "$@"
