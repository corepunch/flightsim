#!/bin/zsh
# Runs the headless checks within one wall-clock budget, including compilation.
set -eu
cd "${0:A:h}/.."
if [[ ${1:-} != --run-core ]]; then
    mkdir -p build
    exec python3 - "$PWD" <<'BUDGET'
import fcntl
import os
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

root = Path(sys.argv[1])
started = time.monotonic()
budget = 10
deadline = started + budget
build = root / "build"
try:
    # Serialize invocations sharing the same object and dependency files.
    with (build / "unit-checks.lock").open("a") as lock:
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise TimeoutError("waiting for the unit checks build lock")
                time.sleep(min(remaining, 0.025))

        with tempfile.TemporaryDirectory(prefix="unit-checks.", dir=build) as qa:
            process = subprocess.Popen(
                ["make", "-f", "tools/UnitChecks.mk", "-j", str(os.cpu_count() or 1),
                 f"RUN_DIR={qa}", "check"], start_new_session=True,
            )
            try:
                result = process.wait(timeout=deadline - time.monotonic())
            except (subprocess.TimeoutExpired, KeyboardInterrupt):
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
                raise
except (subprocess.TimeoutExpired, TimeoutError):
    print(f"FAIL: unit checks exceeded the {budget}-second budget", file=sys.stderr)
    sys.exit(124)

print(f"Unit checks: {time.monotonic() - started:.2f}s / {budget}s budget")
sys.exit(result)
BUDGET
fi
qa=${2:?missing fixture directory}
binary=${3:?missing unit check binary}
# A bare executable's main bundle is its directory: give it the resources the
# shared code reads.
mkdir -p "$qa/games"
ln -s "$PWD/resources/strings" "$qa/strings"
# The flight screen trees, and Arcline's beside them, for the language checks.
ln -s "$PWD/resources/ui" "$qa/ui"
ln -s "$PWD/games/arcline/ui/screens" "$qa/arcline-screens"
source tools/flight-packs.sh
for game in ${(k)game_dirs}; do
    ln -s "$PWD/${game_dirs[$game]}" "$qa/${game_dirs[$game]}"
done
# A game that builds on another (game.json "base"), for the search-path checks.
mkdir -p "$qa/games/z-check-mod/levels"
print '{ "title": "Check", "base": "KestrelFrontier" }' > "$qa/games/z-check-mod/game.json"
print '{ "name": "check", "title": "Check" }' > "$qa/games/z-check-mod/levels/check.json"
mkdir -p "$qa/games/z-check-mod/data/ships"
print '{ "displayName": "Plain", "mesh": "Spitfire", "guns": [[0, 0, -3]], "nozzles": [[0, 0, 3, 0.5]] }' \
    > "$qa/games/z-check-mod/data/ships/zcheck-plain.json"
print '{ "displayName": "Ion boat", "mesh": "Spitfire", "guns": [[0, 0, -3]], "nozzles": [[0, 0, 3, 0.5]], "systems": 0.4,
  "gun": { "ion": true, "damage": 0.2 }, "aiGun": { "damage": 0.3 } }' > "$qa/games/z-check-mod/data/ships/zcheck-ionboat.json"
print '{ "displayName": "Gunship", "mesh": "Spitfire", "guns": [[0, 0, -3]], "nozzles": [[0, 0, 3, 0.5]],
  "hull": 2.5, "shield": 0, "shieldRegen": 0.2,
  "secondary": { "name": "MISSILE", "short": "MSL", "projectile": "torpedo", "rounds": 6, "range": 1800,
                 "maxSpeed": 600, "damage": 0.8, "capitalDamage": 2 } }' > "$qa/games/z-check-mod/data/ships/zcheck-gunship.json"
python3 -I tools/bsp/check_fixture.py "$qa/fixture.bsp"
cp "$binary" "$qa/UnitChecks"
exec "$qa/UnitChecks"
