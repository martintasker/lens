#!/bin/sh
# Builds Lens with plain swiftc (SwiftPM is not usable with the installed
# Command Line Tools). Usage:
#   ./build.sh          build build/Lens.app
#   ./build.sh run      build and launch
#   ./build.sh run --input FILE   same, with a still image instead of the camera
#   ./build.sh checks   build and run the unit checks
set -e
cd "$(dirname "$0")"
mkdir -p build

case "$1" in
analyze)
    # Offline page analysis on still images: ./build.sh analyze <outdir> <image>...
    shift
    swiftc -O -o build/lens-analyze Sources/LensCore/*.swift Sources/LensAnalysis/*.swift Sources/LensAnalyze/*.swift
    exec build/lens-analyze "$@"
    ;;
checks)
    swiftc -O -o build/lens-checks Sources/LensCore/*.swift Sources/LensChecks/*.swift
    exec build/lens-checks
    ;;
esac

APP=build/Lens.app
mkdir -p "$APP/Contents/MacOS"
swiftc -O -o "$APP/Contents/MacOS/Lens" \
    $(find Sources -name '*.swift' -not -path 'Sources/LensChecks/*' -not -path 'Sources/LensAnalyze/*')
mkdir -p "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Lens.icns "$APP/Contents/Resources/Lens.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

# Launch via LaunchServices so the camera permission is attributed to Lens itself.
# With extra arguments (e.g. --input samples/raw3.png) run the binary directly instead,
# which keeps the working directory so relative paths work.
if [ "$1" = run ]; then
    shift
    if [ $# -gt 0 ]; then exec "$APP/Contents/MacOS/Lens" "$@"; fi
    exec open -W "$APP"
fi
exit 0
