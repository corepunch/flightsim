#!/bin/bash
set -euo pipefail
game=games/harbor-district
city="$game/data/maps/smena"
out="$RUNNER_TEMP/harbor-roofs"
mkdir -p "$out"/{before,after,evidence}
# Exact previously accepted main. Only appearance implementation is swapped
# on this disposable runner. Both versions use the identical cooked city.
base=7cc9f620873832cfe5327ef547ca5ce1cb98e7ad
files=(plugins/buildings/src/LCHouse.m plugins/buildings/src/LCRoof.m
       plugins/buildings/textures/catalog.json plugins/buildings/textures/district-art.json
       plugins/buildings/textures/slate-roof.jpg plugins/buildings/textures/villa-roof.jpg)
git fetch --depth=1 --no-tags "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}.git" "$base"
trap 'git restore --source=HEAD --worktree -- "${files[@]}"' EXIT
python3 -B "$game/tools/roof-review-views.py" "$city" "$game/maps/Smena.json" "$out/cameras.json"
python3 - "$city" > "$out/map.before" <<'PY'
from pathlib import Path
import hashlib,sys
for p in sorted(Path(sys.argv[1]).iterdir()):
 if p.is_file():print(p.name,hashlib.sha256(p.read_bytes()).hexdigest())
PY
jobs=$(getconf _NPROCESSORS_ONLN)
for state in after before; do
  if [[ $state == before ]]; then git restore --source="$base" --worktree -- "${files[@]}"; fi
  for test in RoofFinishReview SurveyReview; do
    make -j "$jobs" -f "$game/tests/Checks.mk" review="$test" "build/HarborChecks/Reviews/$test/review"
  done
  HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/RoofFinishReview/review "$city" "$out/$state.json" "$state"
  python3 - "$out/cameras.json" "$city" "$out/$state" <<'PY'
import os,json,subprocess,sys
from pathlib import Path
rows=json.loads(Path(sys.argv[1]).read_text())
cmd=['build/HarborChecks/Reviews/SurveyReview/review',sys.argv[2],'--view',sys.argv[3]]
for i,row in enumerate(rows):cmd.extend([f'roof-{i:02d}',*map(str,row['camera'])])
subprocess.run(cmd,check=True,env=dict(os.environ,HARBOR_FIXED_HOUR='12'))
PY
done
python3 - "$city" > "$out/map.after" <<'PY'
from pathlib import Path
import hashlib,sys
for p in sorted(Path(sys.argv[1]).iterdir()):
 if p.is_file():print(p.name,hashlib.sha256(p.read_bytes()).hexdigest())
PY
cmp "$out/map.before" "$out/map.after"
python3 - "$out" <<'PY'
from pathlib import Path
from PIL import Image,ImageDraw
import json,sys
root=Path(sys.argv[1]);out=root/'evidence'
a,b=[json.loads((root/(state+'.json')).read_text()) for state in ('before','after')]
assert a['houses']==b['houses']==512 and b['sourceFaces']==a['sourceFaces']
assert b['uvChecks']==3*b['sourceFaces']
aa={p['seed']:p for p in a['plans']};bb={p['seed']:p for p in b['plans']}
assert set(aa)==set(bb)
for key in aa:
 assert all(aa[key][field]==bb[key][field] for field in ('district','use','pitched'))
assert b['allRoofTriangles']<=a['allRoofTriangles']*1.25, 'Roof-only triangle budget'
print('Native actual roof-only triangle budget',a['allRoofTriangles'],'->',b['allRoofTriangles'],'covers',a['materials'],'->',b['materials'])
rows=json.loads((root/'cameras.json').read_text())
for page in range(4):
 selected=range(page*4,min((page+1)*4,len(rows)))
 sheet=Image.new('RGB',(1280,len(selected)*405),(19,23,29));d=ImageDraw.Draw(sheet)
 for n,i in enumerate(selected):
  for col,state in enumerate(('before','after')):
   x,y=640*col,405*n;row=rows[i]
   d.text((x+4,y+3),row['name']+' / '+row['view']+' / '+state+' / '+(aa if state=='before' else bb)[row['seed']]['name'],fill='white')
   im=Image.open(root/state/f'roof-{i:02d}.png').convert('RGB');im.thumbnail((640,384));sheet.paste(im,(x+(640-im.width)//2,y+21))
 sheet.save(out/f'roofs-paired-{page+1}.jpg',quality=89,optimize=True)
for f in ('before.json','after.json','cameras.json','map.before'):(out/f).write_bytes((root/f).read_bytes())
assert sum(p.stat().st_size for p in out.iterdir())<5*1024*1024
PY
