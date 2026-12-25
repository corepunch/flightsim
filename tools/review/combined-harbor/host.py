import os,pathlib,subprocess,json
P=pathlib.Path
for name,hour,weak in [('day-plain',12,False),('night-plain',23,False),('day-ledger',12,True)]:
 d=(P('results')/name).resolve();d.mkdir()
 env={**os.environ,'HARBOR_HOST_OUTPUT':str(d),'HARBOR_FIXED_HOUR':str(hour)}
 if weak:env['HARBOR_METAL_WEAK_LEDGER']='1'
 with open(d/'console.txt','w') as f:
  x=subprocess.run(['build/HarborDistrict.app/Contents/MacOS/KestrelFrontier','+set','cl_harborAudio','0'],env=env,stdout=f,stderr=subprocess.STDOUT,timeout=300)
 if x.returncode:print((d/'console.txt').read_text()[-2400:]);x.check_returncode()
 for i,stage in enumerate(('A0','B1','A1','B2','A2','B3','A3','settled')):
  row=json.loads((d/(stage+'-process.json')).read_bytes());assert row['drawnFrames']>=88*(i+1) and row['activeNPCs'] and row['stageTicks']>=90
  expect=862 if i in (0,2,4,6,7) else -566;assert abs(row['cameraX']-expect)<1
  print('HOST',name,stage,*[row[k] for k in ('physical','mallocLive','device','activeCars','activeNPCs')],flush=True)
 if weak:
  rows=json.loads((d/'last-1024-identity.json').read_bytes())
  for r in rows:print('SOURCE',r['format'],r['allocatedBytes'],sorted([(m['differentChannels'],m['source'],m['maxError']) for m in r['matches']])[:2],flush=True)
