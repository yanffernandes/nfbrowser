#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/tool.sh xcodegen generate
# XcodeGen creates an ignored project. Keep the dependency graph in version control.
workspace=NFBrowser.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
mkdir -p "$workspace"
if ! cmp -s Package.resolved "$workspace/Package.resolved"; then
    cp Package.resolved "$workspace/Package.resolved"
fi
