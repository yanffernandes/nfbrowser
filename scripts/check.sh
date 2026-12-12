#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/tool.sh swiftformat --lint .
./scripts/tool.sh swiftlint lint --quiet
