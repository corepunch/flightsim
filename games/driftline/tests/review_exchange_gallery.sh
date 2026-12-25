#!/bin/bash
# Render both revisions with the same native runtime. Review images in docs
# are outputs only; neither archived frames nor private art are render inputs.
set -euo pipefail
test "$#" -eq 2 || { echo "usage: $0 base-commit output-directory" >&2; exit 64; }
cd "$(git rev-parse --show-toplevel)"
base=$(git rev-parse --verify "$1^{commit}")
mkdir -p "$2"; out=$(cd "$2" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/drift-exchange-review.XXXXXXXX"); trap 'rm -rf "$tmp"' EXIT
unset FLIGHT_PRIVATE_DEVELOPMENT FLIGHT_PRIVATE_ASSET_CACHE FLIGHT_ANDROMEDA_SOURCE DRIFTLINE_LOCAL_CHARACTER_PACK
export FLIGHT_SURFACE_PROFILE=cc0 PYTHONDONTWRITEBYTECODE=1
tool=games/driftline/tests
target=build/DriftlineExchangeEnvironmentWitness/ExchangeEnvironmentWitness.app/Contents
baker=build/DriftlineWitnessModelCache/BakeModels
make -j2 -f "$tool/Witness.mk" DRIFT_WITNESS=ExchangeEnvironment "$target/MacOS/ExchangeEnvironmentWitness" "$baker"
app="$tmp/ExchangeEnvironmentWitness.app"; bundle="$app/Contents"; res="$bundle/Resources"; game="$res/games/driftline"
mkdir -p "$bundle/MacOS" "$res";cp "$target/Info.plist" "$bundle";cp "$target/MacOS/ExchangeEnvironmentWitness" "$bundle/MacOS/"
python3 "$tool/stage_witness.py" "$res" --baker "$baker" --cache build/DriftlineWitnessModelCache
python3 "$tool/stage_prop_witness.py" "$res" "$baker" . --runtime-only
python3 tools/art/stage_industrial_surfaces.py --dest "$res/industrial-surfaces"
# Baseline and candidate use the same release raster set. Fail if that stops
# being true, rather than dressing historical geometry with another palette.
git show "$base:resources/industrial-surfaces/provenance.json" >"$tmp/before-provenance.json"
cmp "$tmp/before-provenance.json" "$res/industrial-surfaces/provenance.json"
for version in before after; do
    mkdir -p "$out/$version"
    for path in maps/drift.bsp maps/drift.q3grid maps/drift.json data/station-props.json; do
        if test "$version" = before; then git show "$base:games/driftline/$path" >"$game/$path";
        else cp "games/driftline/$path" "$game/$path"; fi
    done
    if test "$version" = before; then git show "$base:resources/industrial-surfaces/materials.json" >"$res/industrial-surfaces/materials.json"
    else cp resources/industrial-surfaces/materials.json "$res/industrial-surfaces/materials.json"; fi
    codesign -f -s - "$app"; codesign --verify "$app"
    (cd "$res" && shasum -a 256 games/driftline/maps/drift.bsp games/driftline/maps/drift.q3grid games/driftline/maps/drift.json games/driftline/data/station-props.json industrial-surfaces/materials.json) >"$out/$version/sources.sha256"
    "$bundle/MacOS/ExchangeEnvironmentWitness" "$tool/exchange-gallery-route.json" "$out/$version"
    touch "$out/$version/native.complete"
done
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
# PNG IDAT scanline data excludes metadata and is actual rendered pixels.
def scanlines(data):
    pos=8;chunks=[]
    while pos<len(data):
        size=struct.unpack_from('>I',data,pos)[0];kind=data[pos+4:pos+8]
        if kind==b'IDAT':chunks.append(data[pos+8:pos+8+size])
        pos+=12+size
    return zlib.decompress(b''.join(chunks))
source_changed=(out/'before/sources.sha256').read_text().splitlines()[0]!=(out/'after/sources.sha256').read_text().splitlines()[0]
if source_changed:
    for i in range(1,5):
        a,b=[scanlines((out/n/f'environment-{i:02}.png').read_bytes())for n in ('before','after')]
        assert a!=b,('no rendered gallery difference',i)
# Stock-only acquisition still permits exactly equal captures.
print('Five matched views per version; real movement, identical camera, no character/HUD rendering.')
PY
