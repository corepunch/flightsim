"""Portable tactical footprint acceptance; tests use actual compiled Q3 solids."""
import os,subprocess,tempfile
from pathlib import Path
from test_campaign import BASE,ROOT,fixture
from test_cold_return_bsp import Compiled

def main():
    cc=os.getenv('CC','cc')
    level=BASE/'environment/freight-transfer'
    bsp=Compiled(level/'freight-transfer.bsp')
    # Take the axial hulls straight out of the shipped IBSP, in engine metres.
    solids=[]
    for _,(x,y,z,X,Y,Z) in bsp.solid:
        if Y<=.02 or y>=1.82:continue
        row=[round(v*1000) for v in (x,y,z,X,Y,Z)]
        solids.append('{{%d,%d,%d},{%d,%d,%d}}'%tuple(row))
    assert solids
    with tempfile.TemporaryDirectory() as path:
        out=Path(path);(out/'CampaignFixture.h').write_text(fixture(level))
        (out/'SolidFixture.h').write_text('static const WTBox solids[]={'+','.join(solids)+'};\n')
        for src in ('BreachFootprints','BreachFootprintsBSP'):
            subprocess.run([cc,'-O2','-Wall','-Wextra','-Wno-unused-const-variable','-Werror','-std=c11','-x','c','-I',path,
                '-I',str(ROOT/'plugins/world-triggers'),str(BASE/f'tests/{src}.c'),str(BASE/'game/BreachTactics.m'),
                str(ROOT/'plugins/grid/game/Grid.m'),str(ROOT/'plugins/world-triggers/game/WorldMovers.c'),'-lm','-o',str(out/src)],check=True)
            subprocess.run([str(out/src)],check=True)
if __name__=='__main__':main()
