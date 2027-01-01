#!/bin/sh
# Build the download for a GitHub release: scripts/release.sh <version>
#
# Signs with a certificate named "Nest Local Signing", because macOS ties the Dock permission to
# the signature: with ad hoc signing, everyone would have to grant it again after every update.
# To make one: Keychain Access > Certificate Assistant > Create a Certificate,
# name "Nest Local Signing", type "Code Signing". Keep it: a new one resets the permission too.
set -eu
cd "$(dirname "$0")/.."
version=${1:?usage: scripts/release.sh <version>}
scripts/check.sh

# No other certificate: one from Apple would put the maintainer's email address in the download.
NEST_SIGN_ID="Nest Local Signing" NEST_ARCHS="--arch arm64 --arch x86_64" \
    scripts/build.sh "$version"
codesign --verify --strict dist/Nest.app
codesign -dv dist/Nest.app 2>&1 | grep -q "flags=.*runtime"

zip=dist/Nest-$version.zip
rm -f "$zip"
ditto -c -k --keepParent dist/Nest.app "$zip"
shasum -a 256 "$zip"
