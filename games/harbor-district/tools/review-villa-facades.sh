#!/bin/bash
set -euo pipefail
game=games/harbor-district
city="$game/data/maps/smena"
out="$RUNNER_TEMP/harbor-villas"
mkdir -p "$out"/{before,after,evidence}
# Exact main previously accepted, same cooked physical city in both renders.
base=9cca32fb2fca9cf93109f88038970216a3fbfa4b
files=(plugins/buildings/src/LCHouse.m plugins/buildings/src/LCBuildingGenerator.m plugins/buildings/src/LCRoof.m)
git fetch --depth=1 --no-tags "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}.git" "$base"
trap 'git restore --source=HEAD --worktree -- "${files[@]}"' EXIT
python3 -B "$game/tools/villa-review-views.py" "$city" "$game/maps/Smena.json" "$out/cameras.json"
python3 - "$city" > "$out/map.before" <<'PY'
from pathlib import Path
import hashlib,sys
for p in sorted(Path(sys.argv[1]).iterdir()):
 if p.is_file():print(p.name,hashlib.sha256(p.read_bytes()).hexdigest())
PY
jobs=$(getconf _NPROCESSORS_ONLN)
for state in after before; do
 if [[ $state == before ]]; then git restore --source="$base" --worktree -- "${files[@]}"; fi
 for test in VillaArtReview SurveyReview;do
  make -j "$jobs" -f "$game/tests/Checks.mk" review="$test" "build/HarborChecks/Reviews/$test/review"
 done
 HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/VillaArtReview/review "$city" "$out/$state.json"
 python3 - "$out/cameras.json" "$city" "$out/$state" <<'PY'
import os,json,subprocess,sys
from pathlib import Path
rows=json.loads(Path(sys.argv[1]).read_text())
cmd=['build/HarborChecks/Reviews/SurveyReview/review',sys.argv[2],'--view',sys.argv[3]]
for i,r in enumerate(rows):cmd.extend([f'villa-{i:02d}',*map(str,r['camera'])])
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
assert a['villas']==b['villas']==126 and a['shelters']==b['shelters']==29 and a['controls']==b['controls']
aa={p['seed']:p for p in a['plans']};bb={p['seed']:p for p in b['plans']};assert len(aa)==len(a['plans']) and set(aa)==set(bb)
for key in aa:
 left,right=aa[key],bb[key]
 assert all(left[field]==right[field] for field in ('district','use','floors','access'))
 if left['use']==9:assert left['family']==right['family']
 if left['use'] not in (2,9):assert left==right, f'Non-target home changed {key}'
 if left['use']==2:
  for lod in ('skyline','flat','close'):assert left[lod]['bounds']==right[lod]['bounds'], f'Carport extent changed {key} {lod}'
print('PASS: identical physical packet; all carport mesh bounds, real door and sampled window hits, all other detached house meshes match exactly')
for use in (9,2):
 for lod in ('skyline','flat','close'):
  old=[p[lod]['triangles'] for p in aa.values() if p['use']==use];new=[p[lod]['triangles'] for p in bb.values() if p['use']==use]
  old_groups=sum(p[lod]['groups'] for p in aa.values() if p['use']==use);new_groups=sum(p[lod]['groups'] for p in bb.values() if p['use']==use)
  print('Native budget',use,lod,'sum',sum(old),'->',sum(new),'max',max(old),'->',max(new),'delta',round(100*(sum(new)/sum(old)-1),2),'groups',old_groups,'->',new_groups)
  if use==9:assert new_groups<=old_groups*1.16
  if use==2:assert sum(new)<=sum(old)*3 and new_groups<=old_groups*2
  # The trim group only sits on the facade. Preserve old absolute native
  # villa LOD limits and prevent a disproportionate triangle expansion.
  if use==9:assert max(new) < {'skyline':1000,'flat':2500,'close':5000}[lod] and sum(new)<=sum(old)*1.24
rows=json.loads((root/'cameras.json').read_text())
assert len([r for r in rows if r.get('carportSeed')])==4
assert {(aa[r['seed']]['family'],r['floors']) for r in rows}=={(f,n) for f in range(3) for n in (1,2)}
for page in range((len(rows)+3)//4):
 selected=list(range(page*4,min((page+1)*4,len(rows))))
 sheet=Image.new('RGB',(1280,len(selected)*405),(19,23,29));d=ImageDraw.Draw(sheet)
 for n,i in enumerate(selected):
  for col,state in enumerate(('before','after')):
   x,y=640*col,405*n;row=rows[i]
   d.text((x+4,y+3),f"{row['name']} / {row['family']} / {row['floors']}F / {row['view']} / {state}",fill='white')
   im=Image.open(root/state/f'villa-{i:02d}.png').convert('RGB');im.thumbnail((640,384));sheet.paste(im,(x+(640-im.width)//2,y+21))
 sheet.save(out/f'villa-paired-{page+1}.jpg',quality=89,optimize=True)
for f in ('before.json','after.json','cameras.json','map.before'):(out/f).write_bytes((root/f).read_bytes())
assert sum(p.stat().st_size for p in out.iterdir())<5*1024*1024
PY
