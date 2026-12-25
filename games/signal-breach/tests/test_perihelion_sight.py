"""Exhaustive real BSP solid line-of-sight oracle using native Grid rules.

The native game permits grazing a corner with one open route; classify those
exact zero-length contacts separately, never shorten a real solid boundary.
"""
import hashlib,json,os,subprocess,tempfile,unittest
from pathlib import Path
from test_cold_return_bsp import Compiled
from test_perihelion_playability import fixture,vector,GAME,ROOT
from cold_return_tactics import SIGHT_HEIGHT


class PhysicalSight(unittest.TestCase):
    def test_all_real_compiled_sight_lines(self):
        bundle=Path(os.environ.get('PERIHELION_BSP_DIR',GAME/'environment/perihelion-relay'))
        path=bundle/'perihelion-relay.bsp';meta=json.loads((bundle/'battlefield.json').read_text())
        self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(),meta['bspSHA256'])
        bsp=Compiled(path);solid_names={name for name,flags,contents in bsp.shaders if contents&1}
        solid=[(l,f,r,k)for name,(l,bot,f,r,top,k)in bsp.solid if name in solid_names and bot<=SIGHT_HEIGHT<=top]
        self.assertGreater(len(solid),12)
        with tempfile.TemporaryDirectory()as tmp:
            out=Path(tmp);(out/'PerihelionBoardFixture.h').write_text(fixture(meta['tactics']))
            (out/'PerihelionOpaqueFixture.h').write_text('static const double walls[][4]={'+','.join(map(vector,solid))+'};\n')
            subprocess.run([os.environ.get('CC','clang'),'-O2','-x','c','-I',str(out),str(GAME/'tests/PerihelionPhysicalSight.c'),
                str(GAME/'game/BreachTactics.m'),str(ROOT/'plugins/grid/game/Grid.m'),'-lm','-o',str(out/'rays')],check=True)
            result=subprocess.run([str(out/'rays')],capture_output=True,text=True,check=True,timeout=20)
            self.assertIn('zero-length single corner grazes=119',result.stdout);print(result.stdout.strip())


if __name__=='__main__':unittest.main()
