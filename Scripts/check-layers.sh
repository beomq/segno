#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

work="$(mktemp -d "${TMPDIR:-/tmp/}segno-layers.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
target="$(uname -m)-apple-ios17.0-simulator"
xcrun coremlcompiler generate TabTurn/RepeatSign.mlpackage "$work" --language Swift --swift-version 6.0
flags=(-parse-as-library -typecheck -warnings-as-errors -swift-version 6 -sdk "$sdk" -target "$target" -module-cache-path "$work/modules")
core=(TabTurn/Core/*/*.swift TabTurn/Shared/{Localization,TimeFormatting}.swift "$work/RepeatSign.swift")

xcrun swiftc "${flags[@]}" "${core[@]}"
printf '%s\n' 'Core type check passed'
xcrun swiftc "${flags[@]}" "${core[@]}" TabTurn/Infrastructure/*/*.swift
printf '%s\n' 'Core + Infrastructure type check passed'
