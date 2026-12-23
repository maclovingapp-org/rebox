#!/bin/bash
# Builds Rebox and launches the real .app bundle.
#   script/build_and_run.sh            Debug build, then open it
#   script/build_and_run.sh --release  Release build (arm64, Hardened Runtime), then open it
#   script/build_and_run.sh --no-open  build only
# Heavy builds run through the shared build-slot script when it exists (parallel Macloving builds).
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=Debug
OPEN=1
APP_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --release) CONFIG=Release ;;
    --no-open) OPEN=0 ;;
    --) shift; APP_ARGS=("$@"); break ;;
  esac
  shift
done
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/Rebox-local"
mkdir -p "$DERIVED"
command -v xcodegen >/dev/null && xcodegen generate --quiet
xcodebuild -project Rebox.xcodeproj -scheme Rebox -configuration "$CONFIG" \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DERIVED" -allowProvisioningUpdates build \
  > "$DERIVED/last-build.log" 2>&1 || {
    grep -E "error:" "$DERIVED/last-build.log" | grep -v "/SourcePackages/checkouts/" | sort -u | head -40
    echo "Build failed (full log: $DERIVED/last-build.log)"; exit 1; }
grep -E "warning:" "$DERIVED/last-build.log" | grep -v "/SourcePackages/checkouts/\|/ReboxKit/\.build" | sort -u || true
APP="$DERIVED/Build/Products/$CONFIG/Rebox.app"
echo "$APP"
if [ "$OPEN" = 1 ]; then
  open -n "$APP" --args "${APP_ARGS[@]+"${APP_ARGS[@]}"}"
fi
