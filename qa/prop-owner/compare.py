from pathlib import Path
import json,sys,statistics,hashlib
from PIL import Image,ImageChops,ImageStat
root=Path(sys.argv[1]);all={}
for arm in ('old','new'):
 all[arm]=[json.loads((root/(arm+'-'+str(i))/'ownership.json').read_text()) for i in range(3)]
 for run in all[arm]:
  assert len(run)==3
  for x in run:
   assert x['names']>=65 and x['mountedModels']>100 and x['mountedMaterials']>=40
   assert x['mountedImagePayload']>0
   if arm=='new': assert x['heldMaterials']==0 and x['heldGeometry']==0,x
   else: assert x['heldMaterials']>20 and x['heldNominalImageBytes']>0,x
sig={x['semanticDigest'] for runs in all.values() for run in runs for x in run}
assert len(sig)==1,'some original stock prop geometry, sampler, image, emission, material or LOD data changed'
# Each sampled scene is independently constructed, rendered and retired. With
# source and candidate geometry, raster and material descriptors identical,
# require exact same pixels, not just an error cutoff.
for lod in range(2):
 hashes=set()
 for arm in all:
  for cycle in range(3):
   path=root/(arm+'-2')/f'{cycle}-{lod}.bgra';b=path.read_bytes();assert len(b)==768*576*4
   im=Image.frombytes('RGBA',(768,576),b,'raw','BGRA').convert('RGB');assert max(ImageStat.Stat(im).stddev)>10
   hashes.add(hashlib.sha256(b).hexdigest())
   if arm=='new' and cycle==0:im.save(root/f'actual-props-lod{lod}.jpg',quality=92,optimize=True)
 assert len(hashes)==1,'source/candidate/repeat native gallery changed at LOD '+str(lod)
out={}
for arm in all:
 print(arm,'semantic',next(iter(sig)))
 summary={}
 for stage in ['before','mounted','after']:
  for k in ['heapBytes','heapBlocks','physicalFootprint','metalDeviceBytes']:
   # Only two fresh non-snapshot processes. Keep all raw nine mounts/releases
   # including the independent gallery process but never add their stage deltas.
   x=[r[-1][stage][k]for r in all[arm][:2]]
   summary[stage+'.'+k]=x
 for k in ['mountedMaterials','heldMaterials','mountedModels','heldGeometry','mountedImagePayload','heldNominalImageBytes']:summary[k]=[r[-1][k]for r in all[arm][:2]]
 print(json.dumps(summary,sort_keys=True));out[arm]=summary
(root/'summary.json').write_text(json.dumps(out,indent=2)+'\n')
print('PASS: identical real model and material digests, two gallery LODs, independent local lamp emission and no retired material/geometry retained by owner.')
