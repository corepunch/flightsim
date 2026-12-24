#!/bin/bash
# Paired actual photography / ordinary game observation; no synthetic NPCs.
set -euo pipefail
game=games/harbor-district
cur=$game/data/maps/smena
prior=$RUNNER_TEMP/square-recipe
old=$RUNNER_TEMP/square-before
out=$RUNNER_TEMP/square-review
mkdir -p "$prior/maps" "$prior/data/vehicles/lineup" "$old" "$out"/{before,after,old-game,new-game}
cp "$game/game.json" "$prior/"
cp "$game/data/vehicles/lineup/"{fleet,buses}.json "$prior/data/vehicles/lineup/"
cp "$cur/missions.json" "$old/"
python3 - "$game/maps/Smena.json" "$prior/maps/Smena.json" <<'PY'
import json,sys
from pathlib import Path
p=json.loads(Path(sys.argv[1]).read_text());assert len(p.pop('publicSquares'))==1
Path(sys.argv[2]).write_text(json.dumps(p))
PY
uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements plugins/city/tools/city/requirements.txt -- python -B plugins/city/tools/cook.py "$prior/maps/Smena.json" "$old"
uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements plugins/city/tools/city/requirements.txt -- python -B plugins/city/tests/check-square-fit.py
python3 -B plugins/city/tests/check-public-square.py "$old" "$cur"
jobs=$(getconf _NPROCESSORS_ONLN)
for name in SurveyReview HeadlandCrowdReview; do
  make -j "$jobs" -f "$game/tests/Checks.mk" review="$name" "build/HarborChecks/Reviews/$name/review"
done
for side in before after; do
  map="$cur"; active="$out/new-game"; if [[ $side == before ]]; then map="$old"; active="$out/old-game"; fi
  HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/SurveyReview/review "$map" --view "$out/$side" \
    square-path -465 2.1 74 -468 .9 60 \
    square-reverse -465 2.1 42 -461.8 .9 57 \
    square-oblique -478 3.1 70.5 -466 .65 57.0
  HARBOR_FIXED_HOUR=12 HARBOR_TEST_MAP="$map" build/HarborChecks/Reviews/HeadlandCrowdReview/review "--square-$side" "$active"
done
python3 -B "$game/tools/compact-review.py" --output "$out/scene" --size 1600 960 --max-mib 2 \
  --group "$out/before" 3 before --group "$out/after" 3 after
python3 -B "$game/tools/compact-review.py" --output "$out/game" --size 1280 720 --max-mib 1 \
  --group "$out/old-game" square-play before --group "$out/new-game" square-play,square-visit after
