#!/bin/sh
# Builds Lens with plain swiftc (SwiftPM is not usable with the installed
# Command Line Tools). Usage:
#   ./build.sh          build build/Lens.app
#   ./build.sh run      build and launch
#   ./build.sh checks   build and run the unit checks
set -e
cd "$(dirname "$0")"
mkdir -p build

case "$1" in
checks)
    swiftc -O -o build/lens-checks Sources/LensCore/*.swift Sources/LensChecks/*.swift
    exec build/lens-checks
    ;;
esac

APP=build/Lens.app
mkdir -p "$APP/Contents/MacOS"
swiftc -O -o "$APP/Contents/MacOS/Lens" \
    $(find Sources -name '*.swift' -not -path 'Sources/LensChecks/*')
mkdir -p "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Lens.icns "$APP/Contents/Resources/Lens.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

# Launch via LaunchServices so the camera permission is attributed to Lens itself.
[ "$1" = run ] && exec open -W "$APP"
exit 0
