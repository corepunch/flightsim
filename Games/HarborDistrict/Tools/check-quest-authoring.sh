#!/bin/bash
set -euo pipefail

game="$(cd "$(dirname "$0")/.." && pwd)"
tool="$game/Tools/cook-quests.sh"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/harbor-quest-check.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
output="$scratch/pack.json"
"$tool" "$game/Examples/clinic-photo.js" "$output"
python3 - "$output" <<'PY'
import json
import sys
with open(sys.argv[1]) as file:
    quest, = json.load(file)
assert quest["id"] == "clinic-photo"
assert [s["kind"] for s in quest["steps"]] == ["drive", "arrive", "photo", "arrive", "talk"]
assert quest["steps"][2]["target"] == "misty"
PY
cp "$output" "$scratch/good.json"
reject() {
    local why="$1"
    if "$tool" "$scratch/bad.js" "$output" >"$scratch/log" 2>&1; then
        echo "Expected to reject $why" >&2
        exit 1
    fi
    grep -F "$why" "$scratch/log"
    cmp "$output" "$scratch/good.json"
}

echo '[{id:"typo", title:"Typo", steps:[{kind:"photo",objective:"Frame Misty",targte:"misty"}]}]' > "$scratch/bad.js"
reject 'unknown field(s) targte'
echo '[{id:"bad-actor", title:"No actor", steps:[{kind:"photo",objective:"Frame",target:"missing"}]}]' > "$scratch/bad.js"
reject 'invalidStep("bad-actor")'
echo '[{id:"give-me-liberty", title:"Collision", steps:[{kind:"drive",objective:"Board"}]}]' > "$scratch/bad.js"
reject 'duplicateOrEmpty'
echo '[{id:"bad-zone", title:"Off map", steps:[{kind:"arrive",objective:"Never arrive",zone:[500,500]}]}]' > "$scratch/bad.js"
reject 'target zone is outside playable ground'
echo 'throw new Error("Intentional error")' > "$scratch/bad.js"
reject 'Intentional error'
echo 'while (true) {}' > "$scratch/bad.js"
reject 'did not finish in three seconds'
echo 'PASS: cooked five-step JS quest; rejected invalid actor, typo, campaign ID, script error and timeout without replacing good output.'
