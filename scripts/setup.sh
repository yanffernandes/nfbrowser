#!/bin/bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

echo "Checking dependencies..."

ensure_formula() {
    local cmd="$1"
    local formula="$2"

    if command -v "$cmd" >/dev/null 2>&1; then
        echo "  $cmd: ok"
        return 0
    fi

    if ! command -v brew >/dev/null 2>&1; then
        echo "error: Homebrew is required. Install it from https://brew.sh" >&2
        exit 1
    fi

    echo "  Installing $formula..."
    brew list --formula "$formula" >/dev/null 2>&1 || brew install "$formula"

    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "error: Failed to install $cmd" >&2
        exit 1
    fi
    echo "  $cmd: ok"
}

if ! xcodebuild -version >/dev/null 2>&1; then
    echo "Install Xcode and select it in Xcode > Settings > Locations > Command Line Tools." >&2
    exit 1
fi
ensure_formula cmake cmake
ensure_formula ninja ninja
./scripts/tool.sh swiftlint version
./scripts/tool.sh swiftformat --version
./scripts/tool.sh xcodegen --version

if [[ -e .git && -z "${CI:-}" ]]; then
    ensure_formula lefthook lefthook
    lefthook install
    echo "Git hooks installed."
fi

./scripts/setup-cef.sh
echo "Chromium (CEF) ready."

./scripts/generate-project.sh

echo "Ready. Run ./scripts/test.sh or open NFBrowser.xcodeproj."
