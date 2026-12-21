#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
out="$(mktemp -d "${TMPDIR:-/tmp}/camera-deck-usb.XXXXXX")"
trap 'rm -f "$out"/{properties,session,settings}; rmdir "$out"' EXIT
flags=(-swift-version 5 -warnings-as-errors -parse-as-library -O)
xcrun swiftc "${flags[@]}" Properties.swift tests/PropertiesTests.swift -o "$out/properties"
"$out/properties"
xcrun swiftc "${flags[@]}" Properties.swift Settings.swift tests/SettingsTests.swift -o "$out/settings"
"$out/settings"
xcrun swiftc "${flags[@]}" Properties.swift Settings.swift Session.swift tests/SessionTests.swift -o "$out/session"
"$out/session"
