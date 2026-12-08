#!/bin/bash
# The repo's guardrail: layering rules, then build and tests. Run by .githooks/pre-commit.
set -euo pipefail
cd "$(dirname "$0")/.."

# KuzamilCore stays headless: no UI frameworks, and no real adapters (they live in Sources/Kuzamil).
forbidden='^import (AppKit|SwiftUI|ServiceManagement)\b|\bProcess\(|\bNSWorkspace\b|\bNSMetadataQuery\b|\bNSPasteboard\b|\bSMAppService\b'
if hits=$(grep -rnE "$forbidden" Sources/KuzamilCore); then
    echo "check: KuzamilCore must stay headless; move UI and real adapters to Sources/Kuzamil:" >&2
    echo "$hits" >&2
    exit 1
fi

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build -q
swift test -q
