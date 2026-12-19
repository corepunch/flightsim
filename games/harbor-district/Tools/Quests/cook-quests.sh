#!/bin/bash
set -euo pipefail

if [[ $# != 2 ]]; then
    echo "Usage: $0 author.js output.json" >&2
    exit 64
fi
root="$(cd "$(dirname "$0")/../../../.." && pwd)"
game="$root/games/harbor-district"
cache="$root/build/HarborQuestTools"
mkdir -p "$cache"
scratch="$(mktemp -d "$cache/.compile.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# Cache the standalone authoring tool by compiler and source content.
# Neither quest source nor output is a compile dependency.
runtime=($(make -s -C "$root" -f games/harbor-district/Tests/Checks.mk sources))
catalog="$root/plugins/buildings/src/LCPhotoRecord"
sources=("${runtime[@]}" "$catalog.h" "$catalog.m"
    "$game/Tools/Quests/CookQuests.swift" "$game/Swift/SimulationBridge.h"
    "$root/plugins/buildings/src/BuildingAO.h" "$root/plugins/buildings/src/LCFacade.h"
    "$game/Tools/Quests/cook-quests.sh")
key="$({
    xcrun swiftc --version 2>&1
    xcrun --show-sdk-path
    shasum -a 256 "${sources[@]}"
} | shasum -a 256 | cut -d' ' -f1)"
tool="$cache/cook-$key"
if [[ ! -x "$tool" ]]; then
    xcrun clang -fobjc-arc -c "$catalog.m" -o "$scratch/catalog.o"
    xcrun swiftc -module-cache-path "$cache/ModuleCache" -j4 -Onone -framework JavaScriptCore -import-objc-header "$game/Swift/SimulationBridge.h" \
        "${runtime[@]}" \
        "$game/Tools/Quests/CookQuests.swift" "$scratch/catalog.o" -o "$scratch/cook"
    mv -f "$scratch/cook" "$tool"
fi

# The trusted script runs outside the game. Atomically replace only a successful output.
python3 - "$tool" "$1" "$game/Data/Maps/Smena/missions.json" "$2" <<'PY'
import os
from pathlib import Path
import subprocess
import sys
import tempfile

tool, source, stock, destination = sys.argv[1:]
out = Path(destination)
if out.resolve() in (Path(source).resolve(), Path(stock).resolve()):
    sys.exit("Quest pack: output may not replace its script or the stock campaign")
try:
    result = subprocess.run([tool, str(Path(source).resolve()), stock], cwd=Path(stock).parents[5], stdout=subprocess.PIPE, timeout=3, check=False)
except subprocess.TimeoutExpired:
    sys.exit("Quest pack: JavaScript did not finish in three seconds")
if result.returncode:
    sys.exit(1)
if len(result.stdout) > 262144:
    sys.exit("Quest pack: generated JSON exceeds 256 KiB")
try:
    with tempfile.NamedTemporaryFile(dir=out.parent, prefix=".quests-", delete=False) as file:
        pending = file.name
        file.write(result.stdout)
    try:
        os.replace(pending, out)
    finally:
        if os.path.exists(pending):
            os.unlink(pending)
except OSError as error:
    sys.exit(f"Quest pack: {error}")
PY
