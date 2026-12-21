#!/bin/bash
set -euo pipefail

if [[ $# != 1 || ! -d "$1/api/server" ]]; then
  echo "Usage: bash tools/sony/test.sh /path/to/alpha-sdk-api" >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd -P)"
out="$here/../../.exact/sony/tests"
cmake -S "$here" -B "$out" -DCMAKE_BUILD_TYPE=Debug \
  -DALPHA_SDK_API="$(cd "$1" && pwd -P)" -DPROTOCOL_TEST=ON
cmake --build "$out" --parallel 2
bun "$here/tests/protocol.ts" "$out/CameraDeckSonyTest"
