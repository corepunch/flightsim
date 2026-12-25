from pathlib import Path
from array import array
import json
r=Path('results');control=json.loads((r/'data/result.json').read_text());checks=[]
for mode in ('shared-data','shared-element'):
 c=json.loads((r/mode/'result.json').read_text()); print('CONTROL', {k:v for k,v in control.items() if k!='hitRows'});assert (c['uniqueInputData'],c['uniqueElements'])==(65,65 if mode=='shared-element' else 100);print('RESULT',mode, {k:v for k,v in c.items() if k!='hitRows'})
 frames=[];minColors=256
 for f in sorted((r/'data').glob('*.rgba')):
  a=f.read_bytes();b=(r/mode/f.name).read_bytes();assert len(a)==len(b)==460*280*4;minColors=min(minColors,len(set(a[0::4])))
  frames.append((f.name,sum(x!=y for x,y in zip(a,b))))
 mismatch=sum(a!=b for a,b in zip(control['hitRows'],c['hitRows']));assert c['triangles']==control['triangles'] and c['groups']==control['groups'] and c['models']==12
 checks.append({'mode':mode,'cpuReadableGroups':c['cpuReadableGroups'],'groups':c['groups'],'faceHitMismatches':mismatch,'hits':c['effectiveHits'],'pixelDifferences':frames,'minRedLevels':minColors})
 print('ADMISSION',mode, 'cpuReadable',c['cpuReadableGroups'],'/',c['groups'],'differentFaceHits',mismatch,'differentChannels',sum(n for _,n in frames),'minRedLevels',minColors)
(r/'admission.json').write_text(json.dumps(checks))
# Distinguish a useful physical allocation finding from a safe production representation.
assert all(x['minRedLevels']>=4 and x['hits']>0 and x['cpuReadableGroups']==x['groups'] and not x['faceHitMismatches'] and not any(n for _,n in x['pixelDifferences']) for x in checks),'not admitted: see per-contract result; do not roll out'
