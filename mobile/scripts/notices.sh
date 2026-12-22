#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../Wire"
mkdir -p ../Generated
{
    printf 'Camera Deck for iPhone\n\n'
    printf 'Go runtime and standard library\n'
    cat "$(go env GOROOT)/LICENSE"
    for mod in github.com/knallli/alpha2go golang.org/x/crypto golang.org/x/sys; do
        dir="$(go list -m -f '{{.Dir}}' "$mod")"
        printf '\n%s\n\n' "$(go list -m "$mod")"
        if [ -f "$dir/NOTICE" ]; then cat "$dir/NOTICE"; fi
        cat "$dir/LICENSE"
    done
} > ../Generated/ThirdPartyNotices.txt
