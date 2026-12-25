from pathlib import Path
p=Path('games/driftline/tests/PropWitness.m')
s=p.read_text();q='static NSData *Snapshot(';assert s.count(q)==1
s=s.replace(q,Path('tools/review/driftline-prop-memory/FrozenProbe.inc').read_text()+'\n'+q)
q='CHECK([png writeToFile:[output stringByAppendingPathComponent:file] atomically:YES]);';assert s.count(q)==1
p.write_text(s.replace(q,q+'RPRepeat(r,s,cam,file,size,png);'))
