#!/bin/bash
# Compile the app and run hosted tests in a temporary profile, without installing the app.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/setup-cef.sh
./scripts/generate-project.sh
profile="$(mktemp -d)"
trap 'rm -rf "$profile"' EXIT
export TEST_RUNNER_CFFIXED_USER_HOME="$profile"
./scripts/xcbuild-debug.sh test -only-testing:NFBrowserTests "$@"
