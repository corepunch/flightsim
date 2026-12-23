#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
if (( $# == 0 )); then set -- check; fi
for group in "$@"; do
    case "$group" in
        check|assets|geometry|playthrough|simulation|district|buildings|survey|urban) ;;
        *) echo "Usage: $0 [assets|geometry|playthrough|simulation|district|buildings|survey|urban ...]" >&2; exit 2 ;;
    esac
done
exec make -j4 -f games/harbor-district/tests/Checks.mk "$@"
