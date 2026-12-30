#!/bin/sh
# Lint, typecheck and test. Run before every commit.
# Lint runs beside the build; tests reuse that build instead of compiling twice.
cd "$(dirname "$0")/.." || exit 1
xcrun swift-format lint --strict --recursive Sources Tests Package.swift &
lint=$!
swift build --build-tests -Xswiftc -warnings-as-errors &&
    swift test --skip-build -Xswiftc -warnings-as-errors --parallel
tests=$?
wait $lint
lint=$?
[ $tests -eq 0 ] && [ $lint -eq 0 ]
