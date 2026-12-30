#!/bin/sh
# Build dist/Nest.app. Usage: scripts/build.sh [version]
# Set NEST_SIGN_ID to a signing identity; the default signs ad hoc.
set -eu
cd "$(dirname "$0")/.."
version=${1:-0.1.0}
app=dist/Nest.app

swift build -c release
bin=$(swift build -c release --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Nest" "$app/Contents/MacOS/Nest"
cp "$bin/NestStub" "$app/Contents/Resources/NestStub"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"

# Nested code first, then the bundle that seals it.
codesign --force --sign "${NEST_SIGN_ID:--}" "$app/Contents/Resources/NestStub"
codesign --force --sign "${NEST_SIGN_ID:--}" "$app"
echo "$app $version"
