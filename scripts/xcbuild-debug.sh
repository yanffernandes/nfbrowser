#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -eq 0 ]]; then
    ./scripts/setup-cef.sh
    ./scripts/generate-project.sh
    set -- build
fi

# SwiftTermBuildInfoPlugin is pinned in Package.resolved. The flag only applies to this invocation.
xcodebuild "$@" -project NFBrowser.xcodeproj -scheme NFBrowser \
    -destination "platform=macOS" -configuration Debug \
    -derivedDataPath "${NFBROWSER_DERIVED_DATA:-$PWD/.build/DerivedData}" \
    -jobs "${NFBROWSER_JOBS:-4}" \
    -onlyUsePackageVersionsFromResolvedFile -skipPackagePluginValidation \
    CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO
