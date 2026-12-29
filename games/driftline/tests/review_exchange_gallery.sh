#!/bin/bash
# Strict same-runtime native views. Art changes retain the original visual
# proof; an unrelated BSP recook instead proves the scoped authoring and
# corresponding native/physical views remain intact.
set -euo pipefail
test "$#" -eq 2 || { echo "usage: $0 base-commit output-directory" >&2; exit 64; }
cd "$(git rev-parse --show-toplevel)"
base=$(git rev-parse --verify "$1^{commit}")
mkdir -p "$2"; out=$(cd "$2" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/drift-exchange-review.XXXXXXXX"); trap 'rm -rf "$tmp"' EXIT
tool=games/driftline/tests
bash "$tool/review_station_pair.sh" ExchangeEnvironment exchange-gallery-route.json "$base" "$out" 1
python3 - "$out" <<'PY'
import json,sys,math,hashlib,struct,zlib
from pathlib import Path
out=Path(sys.argv[1])
a,b=[json.loads((out/n/'native.json').read_text()) for n in ('before','after')]
assert a['moveGoals']==b['moveGoals']==17 and a['ticks']==b['ticks']
assert a['marketFoodPurchased']==b['marketFoodPurchased']==1
assert a['finalZone']==b['finalZone']=='driftline.zone.customs'
assert a['castExcluded']==b['castExcluded'] and abs(a['travelMetres']-b['travelMetres'])<1e-4
assert len(a['camera'])==len(b['camera'])==5 and all(math.dist(x,y)<1e-4 for x,y in zip(a['camera'],b['camera']))
for i in range(5):
    files=[(out/n/f'environment-{i:02}.png').read_bytes() for n in ('before','after')]
    assert all(v[:8]==b'\x89PNG\r\n\x1a\n' and struct.unpack('>II',v[16:24])==(1280,720) for v in files)
print('Five matched views per version; real movement, identical camera, no character/HUD rendering.')
PY
git show "$base:games/driftline/maps/drift.world.json" >"$tmp/before-world.json"
flags=()
# Be conservative: only actual unchanged dependencies and serialized local
# source enter retention mode. Otherwise preserve the art-change proof.
if git diff --quiet "$base" HEAD -- games/driftline/maps/drift.json games/driftline/data/station-props.json games/driftline/models games/driftline/textures resources/industrial-surfaces; then
    flags+=(--dependencies-unchanged)
fi
if ! cmp -s <(head -n1 "$out/before/sources.sha256") <(head -n1 "$out/after/sources.sha256"); then
    flags+=(--bsp-changed)
fi
python3 "$tool/review_native_map.py" "$out" exchange "$tmp/before-world.json" games/driftline/maps/drift.world.json "${flags[@]}"
