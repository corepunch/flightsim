"""Exact 32-seed traces captured before multi-cell support (Dead Freight #158, tree 6e15e45d).
These hashes pin gameplay rather than screenshots, wall time or compiler padding.
"""
import hashlib,json,os,subprocess,tempfile
from pathlib import Path
from test_campaign import BASE,ROOT,fixture
from test_perihelion_playability import fixture as legacy_fixture
EXPECTED={
    'freight-transfer':'0421838fb6744f1c824e9000a86203b65dc2a732d5da0cd34eff31128bf23d52',
    'perihelion-relay':'4476d37858c0865cd353c9e2b1837232029190d206ad06955270a86e3f1d1a91',
}
def main():
    for level,expected in EXPECTED.items():
        freight=level=='freight-transfer'
        folder=BASE/'environment'/level
        with tempfile.TemporaryDirectory() as work:
            d=Path(work)
            if freight:(d/'CampaignFixture.h').write_text(fixture(folder))
            else:(d/'PerihelionBoardFixture.h').write_text(legacy_fixture(json.loads((folder/'battlefield.json').read_text())['tactics']))
            policy='CampaignPlay.c' if freight else 'PerihelionPlayability.c'
            test=d/'trace.c';test.write_text(f'#include "BreachReplayTrace.h"\n#include "{policy}"\n')
            subprocess.run([os.environ.get('CC','cc'),'-O2','-x','c','-I'+str(BASE/'game'),'-I'+str(BASE/'tests'),
                '-I'+str(d),'-I'+str(ROOT/'plugins/world-triggers'),str(test),str(BASE/'game/BreachTactics.m'),
                str(ROOT/'plugins/grid/game/Grid.m'),str(ROOT/'plugins/world-triggers/game/WorldTriggers.c'),'-lm','-o',str(d/'run')],check=True)
            data=subprocess.check_output([str(d/'run'),'32']);digest=hashlib.sha256(data).hexdigest()
            print(f'{level}: {len(data.splitlines())} replay records, SHA256 {digest}',flush=True)
            assert digest==expected, 'One-cell replay changed; investigate before changing its reference digest'
if __name__=='__main__':main()
