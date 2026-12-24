from pathlib import Path
import sys
p=Path(sys.argv[1]).resolve();t=Path('games/driftline/tests')
for m in t.glob('*Witness.mk'):
    a=m.read_text();old='ln -sfn "$(abspath games)" "$(camdir)/Resources/games"';assert a.count(old)==1
    m.write_text(a.replace(old,'python3 "'+str(p)+'" "$(camdir)/Resources"'))
for m in t.glob('*Witness.m'):
    s=m.read_text();key='EngineRegisterPackages(EngineRegistry.shared);';assert key in s
    m.write_text(s.replace(key,key+'NSLog(@"QA bundle=%@ games=%@ manifest=%@ fleet=%@ trade=%@",NSBundle.mainBundle.resourceURL,FSGames(),FSGameManifest(FSGame()),FSURL(@"data",@"fleet",@"json"),FSURL(@"data/trade",@"commodities",@"json"));'))
