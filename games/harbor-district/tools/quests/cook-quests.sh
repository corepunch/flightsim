#!/bin/bash
set -euo pipefail

if [[ $# != 2 && $# != 3 ]]; then
    echo "Usage: $0 author.js output.json [cooked-map-dir]" >&2
    exit 64
fi
root="$(cd "$(dirname "$0")/../../../.." && pwd)"
game="$root/games/harbor-district"
tool="build/HarborChecks/cook-quests"
make -s -j4 -C "$root" -f games/harbor-district/tests/Checks.mk "$tool"
tool="$root/$tool"

# The trusted script runs outside the game. Atomically replace only a successful output.
python3 - "$tool" "$1" "$game/data/maps/smena/missions.json" "$2" "$root" "${3:-}" <<'PY'
import os
from pathlib import Path
import subprocess
import sys
import tempfile

tool, source, default_stock, destination, root, map_dir = sys.argv[1:]
out = Path(destination)
stock = Path(map_dir).resolve() / "missions.json" if map_dir else Path(default_stock)
if out.resolve() in (Path(source).resolve(), Path(default_stock).resolve(), stock.resolve()):
    sys.exit("Quest pack: output may not replace its script or the stock campaign")
try:
    args = [tool, str(Path(source).resolve()), str(stock)]
    if map_dir:
        args.append(str(Path(map_dir).resolve()))
    result = subprocess.run(args, cwd=root, stdout=subprocess.PIPE, timeout=3, check=False)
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
