#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
sdk="${1:-iphoneos}"
derived="${DECK_DERIVED:-$PWD/Generated/DerivedData}"
lib="$derived/wire/$sdk"
flags=()
case "$sdk" in
    iphoneos)
        flags+=(-configuration Release -destination "generic/platform=iOS" "DEVELOPMENT_TEAM=${DECK_TEAM:?set DECK_TEAM to the Apple development team}")
        if [ "${DECK_PROVISION:-0}" = 1 ]; then flags+=(-allowProvisioningUpdates); fi
        ;;
    iphonesimulator)
        # the simulator needs an app identifier to test real keychain access.
        flags+=(-configuration Debug -destination "generic/platform=iOS Simulator" CODE_SIGN_IDENTITY=-)
        ;;
    *) echo "use iphoneos or iphonesimulator" >&2; exit 2 ;;
esac
./scripts/build-wire.sh "$sdk" "$lib"
./scripts/notices.sh
xcodegen generate --spec project.yml
rev="$(git rev-parse --short=12 HEAD)"
if [ -n "$(git status --porcelain -- . ../tools/usb/Settings.swift ../tools/usb/Properties.swift)" ]; then rev+="-dirty"; fi
xcodebuild -project CameraDeck.xcodeproj -scheme CameraDeck -derivedDataPath "$derived" -sdk "$sdk" \
    "DECK_WIRE_DIR=$lib" "DECK_COMMIT=$rev" "${flags[@]}" build
