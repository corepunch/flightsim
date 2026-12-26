"""Independent storage and route witnesses. No GPU/whole-game savings inferred."""
import json,re,statistics,sys
from pathlib import Path
p=Path(sys.argv[1]);arms=('legacy','two','fused')
def fields(line):return dict(re.findall(r'([\w-]+)=([^\s]+)',line))
def match(text,prefix):return [fields(l) for l in text.splitlines() if l.startswith(prefix)]
audits={};drives={};summary={}
for arm in arms:
 text=(p/f'{arm}-audit.log').read_text()
 picks,=match(text,'native_picks');sur,=match(text,'all real terrain');bld,=match(text,'dense actual owner')
 assert int(picks['positive'])==261 and int(picks['probes'])==261
 assert ('PASS uint32 boundary' in text)
 audits[arm]=dict(picks=picks,surfaces=sur,building=bld)
 for i in range(6):
  text=(p/f'{arm}-{i}.log').read_text()
  assert 'PASS all real demand windows/collision' in text
  row={'ready':match(text,'index_ready')[0],'scene':match(text,'state=road-end')[0],'collision':match(text,'PASS all')[0]['digest'],
       'road':match(text,'normal-road')[0],'cross':match(text,'cell-crossing')[0],
       'residency':match(text,'road-end footprint=')[0]}
  drives[f'{arm}-{i}']=row
 for owner in ('surfaces','building'):
  for k in ('groups','vertices','triangles','semantic-digest','SCN-index'):
   assert audits['legacy'][owner][k]==audits[arm][owner][k],(arm,owner,k)
  assert int(audits[arm][owner]['raw-index'])==(2 if arm=='legacy' else 1)*int(audits[arm][owner]['SCN-index'])
 assert audits[arm]['picks']==audits['legacy']['picks']
 rows=[drives[f'{arm}-{i}'] for i in range(6)]
 for row in rows:
  assert row['collision']=='d7cd6a4ed2ba951b' and row['scene']['digest']=='06cccbfefed05177'
  assert row['road']['updates']=='734' and row['cross']['updates']=='38'
  assert (row['ready']['jobs'],row['ready']['indices'])==('24','105624')
  assert int(row['ready']['stored'])==(4 if arm=='legacy' else 2)*105624
 summary[arm]={k:statistics.median(float(row[group][key])for row in rows) for k,group,key in [
   ('road_p95_ms','road','p95_ms'),('cell_cross_p95_ms','cross','p95_ms'),
   ('malloc_live_B','residency','live-malloc'),('malloc_blocks','residency','live-blocks'),('footprint_B','residency','footprint')]}
print(json.dumps(summary,indent=2));(p/'actual-three-way.json').write_text(json.dumps(dict(summary=summary,audits=audits,roads=drives),indent=2))
# Guard shipping against meaningful slower normal/crossing updates. Small absolute
# padding accounts for timer/worker jitter; 6 runs put every arm in every position.
for k,noise in [('road_p95_ms',.05),('cell_cross_p95_ms',1.)]:
 assert summary['fused'][k]<=summary['legacy'][k]*1.05+noise,(k,summary)
