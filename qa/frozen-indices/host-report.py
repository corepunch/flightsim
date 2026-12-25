from pathlib import Path
import json,sys,statistics
root=Path(sys.argv[1]);report={}
for stage in ('A0','B1','A1','B2','A2','B3','A3','settled'):
 vals=[]
 for arm in ('old','new'):
  armvalues=[]
  for i in range(4):
   row=json.loads((root/f'host-{arm}-{i}'/f'{stage}-process.json').read_text())
   assert (row['width'],row['height'])==(960,540),(arm,i,stage,row)
   assert row['activeNPCs'] and row['activeCars'] and row['drawnFrames']>=88 and row['stageTicks']>=90
   assert abs(row['cameraX']-(862 if stage.startswith('A') or stage=='settled' else -566))<1
   armvalues.append(row)
  vals.append(armvalues)
 report[stage]={}
 for k in ('device','mallocLive','physical','mallocBlocks','mallocAllocated','activeNPCs','activeCars'):
  v=[statistics.median(r[k] for r in arm) for arm in vals];report[stage][k]=v
  print(stage,k,v)
 for k in ('width','height','cameraX','cameraZ','activeNPCs','activeCars','stageTicks','simulation'):
  # Deterministic stock composition is a required comparison control.
  assert len({r[k]for arm in vals for r in arm})==1,(stage,k,vals)
(root/'normal-scnview.json').write_text(json.dumps(report,indent=2))
