#!/bin/bash
# Runs Rebox's unit tests (Swift Testing): API client, syncing, storage,
# sending.
set -euo pipefail
cd "$(dirname "$0")/../Packages/ReboxKit"
swift test --scratch-path "$HOME/Library/Developer/Xcode/DerivedData/Rebox-local/spm" "$@"
