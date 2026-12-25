#!/bin/sh
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
clang -fobjc-arc -O2 -Wall -Wextra -Iplugins/world-triggers -Iplugins/event-actions \
    games/driftline/cgame/DStationRooms.m games/driftline/tests/StationRoomDomain.m \
    plugins/event-actions/game/ActionBindings.m plugins/world-triggers/game/WorldTriggers.c -framework Foundation -o "$d/verify"
"$d/verify" games/driftline/maps
