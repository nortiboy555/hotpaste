#!/bin/bash
# Builds HotPaste.app. Usage: ./build.sh [install]
#   install: replace ~/Applications/HotPaste.app and (re)start it.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/HotPaste.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Resources/Info.plist "$APP/Contents/Info.plist"

swiftc -O -swift-version 5 -target arm64-apple-macos13.0 Sources/*.swift -o build/HotPaste-arm64
swiftc -O -swift-version 5 -target x86_64-apple-macos13.0 Sources/*.swift -o build/HotPaste-x86_64
lipo -create build/HotPaste-arm64 build/HotPaste-x86_64 -output "$APP/Contents/MacOS/HotPaste"
rm build/HotPaste-arm64 build/HotPaste-x86_64

# A real signing identity keeps the code requirement stable, so the Accessibility grant
# survives rebuilds. Without one, fall back to ad-hoc (permission must be re-granted after each build).
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')}"
# Hardened runtime: no library injection (DYLD_INSERT_LIBRARIES) into a process that holds the Accessibility grant.
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"

if [[ "${1:-}" == "install" ]]; then
    DEST="$HOME/Applications/HotPaste.app"
    pkill -x HotPaste 2>/dev/null && sleep 0.5 || true
    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    open -g "$DEST" # -g: do not take focus from the app you are typing in
    echo "Installed and started $DEST"
fi
