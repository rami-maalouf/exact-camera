#!/bin/bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || ! -d "$1/api/server" ]]; then
  echo "Usage: bash tools/sony/build.sh /path/to/prepared/alpha-sdk-api [destination]" >&2
  exit 2
fi

here="$(cd "$(dirname "$0")" && pwd -P)"
out="$here/../../.exact/sony"
cmake -S "$here" -B "$out/build" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.1}" \
  -DALPHA_SDK_API="$(cd "$1" && pwd -P)" -DPROTOCOL_TEST=OFF
cmake --build "$out/build" --config Release --parallel 4
"$out/build/CameraDeckFormatTests"
cmake --install "$out/build" --config Release --prefix "${2:-$out/Sony}"
