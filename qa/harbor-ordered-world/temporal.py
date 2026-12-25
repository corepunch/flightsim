import json,pathlib,sys
r=pathlib.Path(sys.argv[1]);changed=False;different=False
for s in range(3):
 a,b=[json.loads((r/k/f'time-{s}.json').read_text())for k in ('all-f32','mixed')]
 assert len(a)==len(b)==12
 for k,(old,new) in enumerate(zip(a,b)):
  assert len(old)<12000 and len(new)<12000
  if old and k not in (7,8,9):changed=True
  if k in (0,1,2,4,6,7,9,10,11) and old!=new:different=True
  print(f'station={s} capture={k:02} float-only count={len(old)} mixed count={len(new)} edits byte-identical={old==new}; examples {old[:2]} {new[:2]}')
print('Time-matched all-F32 self-change:',changed,'mixed F32 repeat differs from time-matched source-only:',different)
print('Independent original strict status, 0 pass/3 fail:',{k:(r/k/'strict-exit').read_text().strip() for k in ('all-f32','mixed')})
# A diagnostic cannot silently turn a failed shipping test into a pass.
assert all((r/k/'strict-exit').read_text().strip()=='0' for k in ('all-f32','mixed')),'One or more original strict quality gates still failed; do not promote'
