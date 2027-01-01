#!/bin/sh
# Build dist/Nest.app. Usage: scripts/build.sh [version]
# Set NEST_SIGN_ID to a signing identity; the default signs ad hoc.
# Set NEST_ARCHS to build for other Macs, for example "--arch arm64 --arch x86_64".
set -eu
cd "$(dirname "$0")/.."
version=${1:-0.1.0}
app=dist/Nest.app

# shellcheck disable=SC2086  # several words on purpose
swift build -c release ${NEST_ARCHS:-}
# shellcheck disable=SC2086
bin=$(swift build -c release ${NEST_ARCHS:-} --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Nest" "$app/Contents/MacOS/Nest"
cp "$bin/NestStub" "$app/Contents/Resources/NestStub"
# Debug info names the folders of whoever builds.
strip -S "$app/Contents/MacOS/Nest" "$app/Contents/Resources/NestStub"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
# actool needs absolute paths, and reports errors on standard output.
xcrun actool "$PWD/Resources/Nest.icon" --compile "$PWD/$app/Contents/Resources" \
    --app-icon Nest --platform macosx --minimum-deployment-target 26.0 \
    --output-partial-info-plist "$PWD/.build/icon.plist" >.build/icon.log ||
    { cat .build/icon.log && exit 1; }

# Nested code first, then the bundle that seals it. The hardened runtime keeps other programs from
# loading code into Nest and using its permission to control the Dock.
codesign --force --options runtime --sign "${NEST_SIGN_ID:--}" "$app/Contents/Resources/NestStub"
codesign --force --options runtime --sign "${NEST_SIGN_ID:--}" "$app"
echo "$app $version"
