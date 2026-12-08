#!/bin/sh
# Regenerates Resources/Lens.icns from tools/make-icon.swift.
set -e
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
swiftc -O -o "$TMP/make-icon" tools/make-icon.swift
"$TMP/make-icon" "$TMP/Lens.iconset"
iconutil -c icns "$TMP/Lens.iconset" -o Resources/Lens.icns
[ -n "$KEEP_PNG" ] && cp "$TMP/Lens.iconset/icon_512x512@2x.png" "$KEEP_PNG"
rm -rf "$TMP"
