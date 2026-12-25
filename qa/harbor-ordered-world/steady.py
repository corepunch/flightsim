import pathlib,sys
from collections import Counter
r=pathlib.Path(sys.argv[1]);ok=True
for station in range(3):
 for channel in ('color','shadow'):
  a,b,bb,aa=[(r/k/f'first-{channel}-{station}.rgba').read_bytes() for k in ('cold-a0','cold-b0','cold-b1','cold-a1')]
  assert len(a)==len(b)==len(aa)==len(bb) and len(a)%4==0
  # In each process station 0 is the first draw; subsequent stations are
  # compared at the same ordered stage, never mislabelled as cold startup.
  aaerr=sum(x!=y for x,y in zip(a,aa));bberr=sum(x!=y for x,y in zip(b,bb));alpha=a[3::4];cover=sum(v>0 for v in alpha);assert 0<cover<len(alpha)
  coverage=sum((x>0)!=(y>0) for x,y in zip(alpha,b[3::4]));hist=Counter(max(abs(a[i+j]-b[i+j]) for j in range(3)) for i in range(0,len(a),4) if a[i+3] and b[i+3])
  print(station,channel,'same-state F32 repeat changed channels',aaerr,'Q32 repeat',bberr,'coverage',cover,'changed',coverage,'pair max histogram',dict(sorted(hist.items())))
  ok &= aaerr==0 and bberr==0 and coverage==0 and max(hist)<=(0 if channel=='shadow' else 1)
for k in ('steady-a','steady-mixed'):
 status=(r/k/'strict-exit').read_text().strip();print(k,'original 12-pass maximum, exact source equality, outline and hard-shadow gate status',status);ok &= status=='0'
assert ok,'Original same-state quality gate failed; do not promote'
print('PASS: independent first-frame repeats and both real native railway layouts pass the original quality and exact silhouette/shadow criteria.')
