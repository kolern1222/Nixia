#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash tests/check-portable.sh
bash tests/workspace-check.sh
if [ -d /Applications/Antigravity.app ];then
    tmp=$(mktemp -d)
    trap 'rm -r "$tmp"' EXIT
    swiftc -j 1 -disable-batch-mode Handoff.swift tests/HandoffCheck.swift -o "$tmp/link"
    "$tmp/link"
fi
echo "Public preview checks complete"
