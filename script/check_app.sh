#!/bin/bash
# Launches a copy of the Debug app that has another bundle ID, no Dock icon and can't take focus, and writes
# pictures of the onboarding. Proves the real app starts without touching the desktop.
#   script/check_app.sh <folder>
set -euo pipefail
cd "$(dirname "$0")/.."
BUILT="$HOME/Library/Developer/Xcode/DerivedData/Rebox-local/Build/Products/Debug/Rebox.app"
CHECKS="$HOME/Library/Developer/Xcode/DerivedData/Rebox-local/Checks"
# A new path and bundle ID each time, or macOS shows the icon it cached from an earlier check.
WORK="$CHECKS/$$"
rm -rf "$CHECKS"; mkdir -p "$WORK" "$1"
OUT=$(cd "$1" && pwd)
ditto "$BUILT" "$WORK/Rebox.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.macloving.rebox.checks$$" -c "Add :LSUIElement bool true" "$WORK/Rebox.app/Contents/Info.plist"
codesign --force --deep --sign - "$WORK/Rebox.app" 2>/dev/null
# Ends the app itself if it hangs.
perl -e 'alarm 120; exec @ARGV' "$WORK/Rebox.app/Contents/MacOS/Rebox" -ReboxSnapshots "$OUT"
