#!/bin/zsh
# Builds Caffeinate.app (universal, size-optimized) into ./build.
# Usage: ./build.sh            build only
#        ./build.sh install    build and copy to /Applications
set -euo pipefail
cd "${0:A:h}"

APP=build/Caffeinate.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj
[[ -f Resources/AppIcon.icns ]] || swift scripts/make-icon.swift .

for arch in arm64 x86_64; do
  swiftc -Osize -swift-version 5 -whole-module-optimization \
    -target "$arch-apple-macos14.0" \
    -o "build/obj/Caffeinate-$arch" Sources/*.swift
done
lipo -create build/obj/Caffeinate-arm64 build/obj/Caffeinate-x86_64 -output "$APP/Contents/MacOS/Caffeinate"
strip -x "$APP/Contents/MacOS/Caffeinate"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
  pkill -x Caffeinate 2>/dev/null || true
  rm -rf /Applications/Caffeinate.app
  cp -R "$APP" /Applications/
  open /Applications/Caffeinate.app
  echo "Installed to /Applications/Caffeinate.app"
fi
