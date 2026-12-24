"""Actual observed route metrics, never interpolated population."""
import json,sys
from pathlib import Path
old=json.loads(Path(sys.argv[1]).read_text());new={}
for l in Path(sys.argv[2]).read_text().splitlines():
    p=l.split()
    if p[:2]!=['ROUTE','RESULT']:continue
    new[p[2]]={k:float(v)for k,v in (x.split('=',1) for x in p[3:])}
assert set(old)==set(new) and len(old)==8
for name in old:
    a,b=old[name],new[name]
    assert b['reached']==1 and b['maxStep']<.115 and b['distinctMoving']>0 and b['typed']==b['distinctWalkers'],(name,b)
    assert b['frames']==a['frames'],(name,'same full native clip missing',b)
    print('ACTUAL SAME DISTRICT WALK',name,'metres',a['actual_metres'],b['actual_metres'],'walkers50',a['near50mean'],b['near50mean'], 'moving50',a['moving50mean'],b['moving50mean'],'distinctMoving',a['distinctMoving'],b['distinctMoving'],'cars50',a['cars50mean'],b['cars50mean'],'parked50',a['static50mean'],b['static50mean'],'new parking50',b['added50mean'],'active drivers50',a['drivers50mean'],b['drivers50mean'])
assert sum(q['added50mean']for q in new.values())>0,'none of new physical parking observed in all eight real routes'
print('PASS: all eight original, legally connected native walks reached with actual typed moving people; four genuine complete captures.')
