#!/bin/bash
# Builds Tailscale Status.app as a universal binary (Apple Silicon + Intel),
# installs it to ~/Applications and launches it.
#   ./build.sh            build, install and launch
#   ./build.sh --no-install   just build into ./build
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Tailscale Status.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS"

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos13" \
    Sources/main.swift -o "build/TailscaleStatus-$arch"
done
lipo -create build/TailscaleStatus-arm64 build/TailscaleStatus-x86_64 \
  -output "$APP/Contents/MacOS/TailscaleStatus"
rm build/TailscaleStatus-arm64 build/TailscaleStatus-x86_64

cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"

if [ "${1:-}" = "--no-install" ]; then exit 0; fi

mkdir -p "$HOME/Applications"
pkill -x TailscaleStatus 2>/dev/null || true
rm -rf "$HOME/Applications/Tailscale Status.app"
cp -R "$APP" "$HOME/Applications/"
open "$HOME/Applications/Tailscale Status.app"
echo "Installed and launched ~/Applications/Tailscale Status.app"
