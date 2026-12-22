#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../Wire"
export DECK_SDK="${1:?pass iphoneos or iphonesimulator}" DECK_TARGET=arm64-apple-ios17.0
dest="${2:?pass an absolute library output directory}"
flags=(-trimpath -mod=readonly)
case "$DECK_SDK" in
    iphoneos) ;;
    iphonesimulator) DECK_TARGET+="-simulator"; flags+=("-tags=decksim") ;;
    *) echo "unknown ios sdk" >&2; exit 2 ;;
esac
export SDKROOT="$(xcrun --sdk "$DECK_SDK" --show-sdk-path)"
# include the target in the go cache key. both sdk builds use goos=ios.
export CGO_ENABLED=1 GOOS=ios GOARCH=arm64 CC="$(xcrun --sdk "$DECK_SDK" --find clang)"
export CGO_CFLAGS="-O2 -target $DECK_TARGET -isysroot $SDKROOT"
export CGO_LDFLAGS="-target $DECK_TARGET -isysroot $SDKROOT"
mkdir -p "$dest"
go build -buildmode=c-archive -ldflags="-s -w" "${flags[@]}" -o "$dest/libCameraWire.a" .
