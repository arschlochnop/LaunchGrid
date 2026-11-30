#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# Swift Testing requires Xcode's developer directory when xcode-select points to CommandLineTools.
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    ACTIVE_DIR="$(xcode-select -p 2>/dev/null || true)"
    if [[ "$ACTIVE_DIR" == "/Library/Developer/CommandLineTools" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
        export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    fi
fi

swift test "$@"
