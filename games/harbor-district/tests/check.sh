#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
if (( $# == 0 )); then set -- check; fi
for group in "$@"; do
    case "$group" in
        check|assets|geometry|character-actions|character-animation-core|character-animation|footwork|player|player-grade|pedestrian-traffic|pedestrian-traffic-world|civilian-vehicles|playthrough|simulation|district|buildings|survey|urban|navigation|checkpoint|checkpoint-world) ;;
        *) echo "Usage: $0 [assets|geometry|character-actions|character-animation-core|character-animation|footwork|player|player-grade|pedestrian-traffic|pedestrian-traffic-world|civilian-vehicles|playthrough|simulation|district|buildings|survey|urban|navigation|checkpoint|checkpoint-world ...]" >&2; exit 2 ;;
    esac
done
exec make -j4 -f games/harbor-district/tests/Checks.mk "$@"
