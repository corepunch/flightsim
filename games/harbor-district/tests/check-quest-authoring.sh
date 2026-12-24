#!/bin/bash
set -euo pipefail

game="$(cd "$(dirname "$0")/.." && pwd)"
tool="$game/tools/quests/cook-quests.sh"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/harbor-quest-check.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
output="$scratch/pack.json"
"$tool" "$game/examples/market.js" "$output"
python3 - "$output" <<'PY'
import json
import sys
with open(sys.argv[1]) as file:
    quest, = json.load(file)
assert quest["id"] == "market"
assert [s["kind"] for s in quest["steps"]] == ["drive", "arrive", "photo", "arrive", "talk"]
assert quest["steps"][2]["target"] == "walker-150"
PY
cp "$output" "$scratch/good.json"
# The exact current layered map includes a real Summit/North Ridge crossing.
"$tool" "$game/examples/tunnel-checkpoint.js" "$scratch/deck.json"
python3 - "$scratch/deck.json" <<'PYDECK'
import json,sys
with open(sys.argv[1]) as file:
    quest,=json.load(file)
step,=quest['steps']
assert quest['id']=='tunnel-checkpoint' and step['layer']=='deck' and step['elevation']==15.02
PYDECK
"$tool" "$game/examples/salt-air.js" "$scratch/salt-air.json"
python3 - "$scratch/salt-air.json" <<'PYSALT'
import json,sys
quest,=json.load(open(sys.argv[1]))
a,b,c=quest['steps']
assert quest['id']=='salt-air'
assert [s['kind'] for s in (a,b,c)]==['arrive','arrive','talk']
assert all(s['stop'] and s['requireVehicle'] for s in (a,b))
assert a['zone']==[-818,672] and b['zone']==[778.61,-235.30]
assert b['radius']==1.6 and c['place']==[941,-194] and c['target']=='walker-150'
PYSALT
"$tool" "$game/examples/late-shift-ride.js" "$scratch/ride.json"
python3 - "$scratch/ride.json" <<'PYRIDE'
import json,sys
quest,=json.load(open(sys.argv[1]))
a,b,c,d=quest['steps']
assert quest['id']=='late-shift-ride'
assert [s['kind'] for s in (a,b,c,d)]==['talk','drive','arrive','arrive']
assert b['target']=='parked-0' and all(s['requireCar']=='parked-0' and s['requireVehicle'] and s['stop'] for s in (c,d))
assert c['boardOnComplete']==d['requirePassenger']==d['dropOnComplete']=='walker-150'
assert c['pickupAt']==a['place']==[-60.205,-112] and c['zone']==[-60,-115.3] and d['zone']==[39.69,-235.30] and d['dropAt']==[39.577,-232]
PYRIDE
reject() {
    local why="$1"
    if "$tool" "$scratch/bad.js" "$output" >"$scratch/log" 2>&1; then
        echo "Expected to reject $why" >&2
        exit 1
    fi
    grep -F "$why" "$scratch/log"
    cmp "$output" "$scratch/good.json"
}

echo '[{id:"typo", title:"Typo", steps:[{kind:"photo",objective:"Frame pedestrian",targte:"walker-150"}]}]' > "$scratch/bad.js"
reject 'unknown field(s) targte'
echo '[{id:"bad-actor", title:"No actor", steps:[{kind:"photo",objective:"Frame",target:"missing"}]}]' > "$scratch/bad.js"
reject 'Invalid step in mission bad-actor'
echo 'const q = {id:"same", title:"Collision", steps:[{kind:"drive",objective:"Board"}]}; [q,q]' > "$scratch/bad.js"
reject 'Invalid or duplicate mission'
echo '[{id:"bad-zone", title:"Off map", steps:[{kind:"arrive",objective:"Never arrive",zone:[1500,1500]}]}]' > "$scratch/bad.js"
reject 'Target zone is outside playable ground'
echo 'throw new Error("Intentional error")' > "$scratch/bad.js"
reject 'Intentional error'
echo '[{id:"bad-deck",title:"No deck",steps:[{kind:"arrive",objective:"Stop",zone:[-120,-968],layer:"deck",elevation:34.1}]}]' > "$scratch/bad.js"
reject 'Target zone is not on the specified deck elevation'
echo '[{id:"water",title:"Water",steps:[{kind:"arrive",objective:"Stop",zone:[918,-700]}]}]' > "$scratch/bad.js"
reject 'Target zone is outside playable ground'
echo '[{id:"bad-layer",title:"No elevation",steps:[{kind:"arrive",objective:"Stop",zone:[-120,-968],layer:"deck"}]}]' > "$scratch/bad.js"
reject 'Invalid step in mission bad-layer'
echo '[{id:"remote-board",title:"Remote",steps:[{kind:"arrive",objective:"Board",zone:[-60,-115.3],boardOnComplete:"walker-150",pickupAt:[-60.205,-112],requireVehicle:true,stop:true}]}]' > "$scratch/bad.js"
reject 'Invalid step in mission remote-board'
echo '[{id:"moving-board",title:"Moving",steps:[{kind:"arrive",objective:"Board",zone:[-60,-115.3],requireCar:"parked-0",requireVehicle:true,boardOnComplete:"walker-150",pickupAt:[-60.205,-112]}]}]' > "$scratch/bad.js"
reject 'Invalid step in mission moving-board'
echo '[{id:"remote-drop",title:"Remote",steps:[{kind:"arrive",objective:"Drop",zone:[39.69,-235.3],dropAt:[100,-232],requireCar:"parked-0",requireVehicle:true,stop:true,requirePassenger:"walker-150",dropOnComplete:"walker-150"}]}]' > "$scratch/bad.js"
reject 'Invalid step in mission remote-drop'
echo '[{id:"absent-drop",title:"No Passenger",steps:[{kind:"arrive",objective:"Drop",zone:[39.69,-235.3],dropAt:[39.577,-232],requireCar:"parked-0",requireVehicle:true,stop:true,dropOnComplete:"walker-150"}]}]' > "$scratch/bad.js"
reject 'Invalid step in mission absent-drop'
echo 'while (true) {}' > "$scratch/bad.js"
reject 'did not finish in three seconds'
echo 'PASS: cooked five-step JS quest and actual tunnel checkpoint and Salt Air; rejected wrong deck/water/layer, invalid actor, typo, duplicate ID, script error and timeout without replacing good output.'
