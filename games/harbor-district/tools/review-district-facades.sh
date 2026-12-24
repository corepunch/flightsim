#!/bin/bash
# Same cooked city, physical data untouched. Actual native street images/game views only.
set -euo pipefail
game=games/harbor-district
map=$game/data/maps/smena
out=$RUNNER_TEMP/harbor-district-art
base=$out/baseline
mkdir -p "$out"/{before,after,game-before,game-after,evidence,bench}
python3 -B plugins/city/tests/check-district-art.py "$map" "$base" --make-legacy-projection --recipe "$game/maps/Smena.json"
python3 -B "$game/tools/district-facade-views.py" "$map" "$game/maps/Smena.json" "$out/cameras.json"
jobs=$(getconf _NPROCESSORS_ONLN)
for test in DistrictFacadeReview SurveyReview CrowdReview BenchSeatingReview; do
  make -j "$jobs" -f "$game/tests/Checks.mk" review="$test" "build/HarborChecks/Reviews/$test/review"
done
for state in before after; do
  city="$map"; [[ $state != before ]] || city="$base"
  HARBOR_FIXED_HOUR=12 HARBOR_TEST_MAP="$city" build/HarborChecks/Reviews/DistrictFacadeReview/review "$out/$state.json"
  # The atlas is a real native camera capture of every district. Only the
  # candidate atlas and paired major-region views are kept, not raw files.
  python3 - "$out/cameras.json" "$city" "$out/$state" "$state" <<'PY'
import json,subprocess,sys,os
from pathlib import Path
rows=json.loads(Path(sys.argv[1]).read_text());major={'Old Town','Garden Heights','Market','Hotel Row','Financial District','Beverly Ridge','Mill Courts','South Port','Beachfront','Ocean Downtown'}
args=['build/HarborChecks/Reviews/SurveyReview/review',sys.argv[2],'--view',sys.argv[3]]
for i,r in enumerate(rows):
    if sys.argv[4]=='before' and r['name'] not in major:continue
    args.extend([f'district-{i:02d}',*map(str,r['camera'])])
subprocess.run(args,env=dict(os.environ,HARBOR_FIXED_HOUR='12'),check=True)
PY
  HARBOR_FIXED_HOUR=12 HARBOR_TEST_MAP="$city" build/HarborChecks/Reviews/CrowdReview/review "$out/game-$state"
done
# Positive natural bench cycle on precise new map; the old body/clip hashes,
# colliders and attachment records have not changed at all.
HARBOR_TEST_MAP="$map" build/HarborChecks/Reviews/BenchSeatingReview/review "$out/bench" 180 --render > "$out/bench.log"
grep -E '^BENCH |^CAP (lowering|seated|rising)' "$out/bench.log"
python3 - "$out" <<'PY'
import json,sys
from pathlib import Path
from PIL import Image,ImageDraw
root=Path(sys.argv[1]);out=root/'evidence';cams=json.loads((root/'cameras.json').read_text());a=json.loads((root/'before.json').read_text());b=json.loads((root/'after.json').read_text())
assert a['plans']==b['plans']==1447 and not a['profiled'] and b['profiled']==1418
assert b['localVolumes']>=b['upperVolumes']*.97
x={(r['seed'],r['cell']):r['triangles'] for r in a['samples']};y={(r['seed'],r['cell']):r['triangles'] for r in b['samples']};assert set(x)==set(y)
old=[sum(r[i] for r in x.values()) for i in range(3)];new=[sum(r[i] for r in y.values()) for i in range(3)]
original={(r['seed'],r['cell']) for r in a['samples'] if r['hashSample']}
assert original=={(r['seed'],r['cell']) for r in b['samples'] if r['hashSample']} and len(original)==26
sample_old=[sum(x[k][i] for k in original) for i in range(3)];sample_new=[sum(y[k][i] for k in original) for i in range(3)]
print('Native actual measured window hits:',a['windows'],'->',b['windows'],'original 26 3 LOD triangles:',sample_old,'->',sample_new,'tall + sample',len(x),old,'->',new)
bench=(root/'bench.log').read_text();assert 'BENCH fixture=' in bench and all(f'CAP {phase} ' in bench for phase in ('lowering','seated','rising'))
# Compose only label/contact sheets from genuine native photographs. Never
# draw a replacement building or hide a bad match; before and after identical camera.
def photo(path):
    im=Image.open(path).convert('RGB');im.load();return im

def sheet(name,items,cols,width=480,height=288):
    rowh=height+21;im=Image.new('RGB',(cols*width,((len(items)+cols-1)//cols)*rowh),(19,23,29));d=ImageDraw.Draw(im)
    for i,(label,path) in enumerate(items):
        x,y=i%cols*width,i//cols*rowh;frame=photo(path);frame.thumbnail((width,height));im.paste(frame,(x+(width-frame.width)//2,y+21));d.text((x+5,y+5),label,fill='white')
    im.save(out/name,quality=87,optimize=True)
for offset in (0,10,20):
    sheet(f'district-atlas-{offset//10+1}.jpg',[(r['name'],root/'after'/f'district-{i:02d}.png') for i,r in list(enumerate(cams))[offset:offset+10]],2)
paired=[(i,r) for i,r in enumerate(cams) if (root/'before'/f'district-{i:02d}.png').is_file()]
for offset in (0,5):
    sheet(f'facades-paired-{offset//5+1}.jpg',[(r['name']+' / '+side,root/side/f'district-{i:02d}.png') for i,r in paired[offset:offset+5] for side in ('before','after')],2,640,384)
sheet('gameplay-paired.jpg',[(label+' / '+side,root/f'game-{side}'/(file+'.png')) for file,label in (('start','Mission start'),('downtown','Union / Hotel Row'),('old-town','Market public path')) for side in ('before','after')],2,640,360)
for f in ('before.json','after.json','cameras.json'):(out/f).write_bytes((root/f).read_bytes())
assert sum(p.stat().st_size for p in out.iterdir())<5*1024*1024
# Keep genuine already-rendered review sheets even when this visual QA
# rejects cost. An artifact is evidence, not a passing decision.
assert all(v<=u*1.25 for u,v in zip(sample_old,sample_new)),'Original sample detail increase above 25%'
assert all(v<=u*1.25 for u,v in zip(old,new)),'Tall + sample detail increase above 25%'
PY
