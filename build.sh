#!/bin/bash
# Builds Focal.app into ./build. Usage: ./build.sh [--run] [--install]
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP="build/Focal.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Focal" "$APP/Contents/MacOS/Focal"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] || swift Scripts/make-icon.swift Resources
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Sign with a real identity if one exists (keeps the Accessibility grant across rebuilds), else ad-hoc.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID|Focal/ {print $2; exit}')"
codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"

for arg in "$@"; do
  case "$arg" in
    --install)
      pkill -x Focal 2>/dev/null || true
      rm -rf /Applications/Focal.app
      cp -R "$APP" /Applications/Focal.app
      APP="/Applications/Focal.app"
      echo "Installed to $APP" ;;
  esac
done
for arg in "$@"; do
  if [ "$arg" = "--run" ]; then
    pkill -x Focal 2>/dev/null || true
    # Wait for the old copy to fully quit, or macOS refuses the launch (error -600).
    for _ in $(seq 1 50); do pgrep -x Focal >/dev/null || break; sleep 0.1; done
    # Launch Services can lag a moment behind the old process exiting; give it a beat, retry once.
    sleep 0.4
    open "$APP" 2>/dev/null || { sleep 1.2; open "$APP"; }
  fi
done
exit 0
