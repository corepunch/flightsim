#!/bin/bash
# Compile the production renderer against the same WorldScene used by the app.
set -euo pipefail
base=Games/HarborDistrict
dir="$1"
clang -std=c17 -O2 -c Sources/Shared/ShipMove.c -o "$dir/ship.o"
clang -fobjc-arc -c Sources/World/World.m -o "$dir/world.o"
clang -fobjc-arc -ISources/Common -ISources/Shared -c Sources/Common/Localization.m -o "$dir/localization.o"
clang -fobjc-arc -c Sources/Shared/FileSystem.m -o "$dir/filesystem.o"
optimization=-Onone
if [[ "$2" == "CityProfile" ]]; then optimization=-O; fi
sources=("$base/Tests/$2.swift")
case "$2" in
    VehicleLineup|CheckPanelPaint) sources+=("$base/Tests/VehicleBudget.swift") ;;
esac
swiftc -module-cache-path build/HarborChecks/ModuleCache "$optimization" -j 4 -import-objc-header "$base/Swift/GameBridge.h" "$base"/Swift/*.swift \
    "${sources[@]}" "$dir/ship.o" "$dir/world.o" "$dir/localization.o" "$dir/filesystem.o" -o "$dir/review"
