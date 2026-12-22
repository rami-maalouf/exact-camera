#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
workdir="$(mktemp -d "${TMPDIR:-/tmp}/camera-deck-tests.XXXXXX")"
trap 'rm -f "$workdir/tests"; rmdir "$workdir"' EXIT
(
    cd Wire
    go mod download
    go mod verify
    go vet ./...
    go test -race -timeout 45s ./...
    go test -tags decksim -run '^TestHostScope$' .
)
fixture="$(cd Wire && go list -m -f '{{.Dir}}' github.com/knallli/alpha2go)/ptpip/testdata/a6700-9209.bin"
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
    ../tools/usb/{Properties,Settings}.swift Sources/Core/*.swift Tests/CoreTests.swift -o "$workdir/tests"
"$workdir/tests" "$fixture" "$workdir"
