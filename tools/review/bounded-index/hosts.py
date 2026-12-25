import os,json,pathlib,subprocess,sys
P=pathlib.Path
name=sys.argv[1]
for hour in (12,23):
 dst=(P('results')/('host-%s-%d'%(name,hour))).resolve();dst.mkdir()
 env={**os.environ,'HARBOR_METAL_WEAK_LEDGER':'1','HARBOR_HOST_OUTPUT':str(dst),'HARBOR_FIXED_HOUR':str(hour)}
 with open(dst/'console.txt','w') as f:
  proc=subprocess.run(['build/HarborDistrict.app/Contents/MacOS/KestrelFrontier','+set','cl_harborAudio','0'],env=env,stdout=f,stderr=subprocess.STDOUT,timeout=300)
 if proc.returncode: print((dst/'console.txt').read_text()[-3000:]);proc.check_returncode()
 for i,stage in enumerate(('A0','B1','A1','B2','A2','B3','A3','settled')):
  row=json.loads((dst/(stage+'-process.json')).read_bytes())
  assert row['drawnFrames']>=88*(i+1) and row['activeNPCs'] and row['stageTicks']>=90
  census=json.loads((dst/(stage+'.json')).read_bytes());idx=[v for k,v in census['creationSites'].items() if k.startswith('buffer | SceneKit:-[SCNMTLResourceManager _bufferForData:bytesPerIndex:]') and '_executeDrawCommand:' in k]
  assert len(idx)==1,(name,hour,stage,idx)
  if name=='after':
   ctl=P('results')/('host-before-%d'%hour);prev=json.loads((ctl/(stage+'-process.json')).read_bytes());orig=json.loads((ctl/(stage+'.json')).read_bytes())
   for key in ('activeNPCs','activeCars','cameraX','cameraZ','width','height'):assert row[key]==prev[key],(hour,stage,key)
   for key in ('uniqueGeometries','uniqueMaterials','primitiveInstances'):assert orig[key]==census[key],(hour,stage,key,orig[key],census[key])
   old=[v for k,v in orig['creationSites'].items() if k.startswith('buffer | SceneKit:-[SCNMTLResourceManager _bufferForData:bytesPerIndex:]') and '_executeDrawCommand:' in k][0]
   print('NORMAL',hour,stage,'index',old,idx[0],'Metal',prev['device'],row['device'],'malloc',prev['mallocLive'],row['mallocLive'],'physical',prev['physical'],row['physical'],flush=True)
