"""Guard below-board Scener details against tactical geometry regressions.

If COLD_RETURN_SCENER names the canonical OBJ exporter, additionally verify
actual authored meshes reach the current q3map2 ASE/brush/light input path.
No shell build, q3 compilation, GPU, private assets or runtime is needed here.
"""
from copy import deepcopy
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import cold_return
from cold_return_outboard import assemble,export_scener,validate_placement,contains
from cold_return_tactics import compile_grid
from cook_cold_return_bsp import build

SCENER=os.environ.get('COLD_RETURN_SCENER')


def original():
    plan=json.loads(cold_return.PLAN.read_text());plan.pop('outboardAssemblies')
    return cold_return.expand(plan)


class OutboardContracts(unittest.TestCase):
    def test_existing_world_collision_routes_and_grid_byte_exact(self):
        a,b=original(),cold_return.load()
        rows=b.pop('outboardAssemblies');a.pop('outboardAssemblies')
        self.assertEqual(len(rows),1)
        self.assertEqual(a,b,'Every real existing art, clip, route and actor spot must be unchanged')
        self.assertEqual(compile_grid(a),compile_grid(b))
        self.assertEqual(len(b['solids']),125)
        self.assertEqual(len(b['deck']),15)

    def test_safe_enclosure_and_real_host_required_even_without_scener(self):
        level=cold_return.load();row=level['outboardAssemblies'][0]
        self.assertTrue(validate_placement(level,row).is_file())
        invalid=deepcopy(row);invalid['envelope'][4]=0.1
        with self.assertRaisesRegex(ValueError,'gameplay clearance'):validate_placement(level,invalid)
        invalid=deepcopy(row);invalid['hostWall'][0]-=0.1
        with self.assertRaisesRegex(ValueError,'pressure wall missing'):validate_placement(level,invalid)
        invalid=deepcopy(row);invalid['envelope'][0]=33
        with self.assertRaisesRegex(ValueError,'walkable deck'):validate_placement(level,invalid)
        invalid=deepcopy(row);invalid['quarterTurns']=4
        with self.assertRaisesRegex(ValueError,'rigid compass rotation'):validate_placement(level,invalid)
        invalid=deepcopy(row);invalid['prefab']='../unverified'
        with self.assertRaisesRegex(ValueError,'prefab name'):validate_placement(level,invalid)
        with self.assertRaisesRegex(ValueError,'actual Scener export'):assemble(level,{})
        with self.assertRaisesRegex(ValueError,'Explicitly export every authored'):build(level,{})

    @unittest.skipUnless(SCENER,'Set COLD_RETURN_SCENER to validate the actual canonical model export')
    def test_real_scener_export_and_exact_q3_input_contract(self):
        level=cold_return.load();base=original()
        with tempfile.TemporaryDirectory() as tmp:
            out=export_scener(level,SCENER,tmp);faces,lights,receipts=out
            self.assertEqual(len(receipts),1);self.assertEqual(len(lights),2)
            row=level['outboardAssemblies'][0];receipt=receipts[0]
            self.assertGreater(receipt['bakedTriangles'],1700)
            self.assertLessEqual(receipt['rawTriangles'],row['triangleBudget'])
            self.assertEqual(len(faces),receipt['bakedTriangles'])
            self.assertTrue(all(contains(row['envelope'],p)for _,tri,_ in faces for p in tri))
            self.assertTrue(all(p[1]<-.35 for _,tri,_ in faces for p in tri))
            # Visible from the ordinary bridge edge without moving the rail
            # or hiding the void under a full-width platform.
            nearest=min(p[0]for _,tri,_ in faces for p in tri)
            self.assertGreater(nearest-level['bridge'][2],.70)
            self.assertLess(nearest-level['bridge'][2],1.0)
            self.assertEqual(lights[0]['normal'],(0.,-.82,-.57))
            # UVs are the existing four equipment atlas tiles, never a new texture.
            self.assertTrue(all(0<u<1 and 0<v<1 for _,_,uv in faces for u,v in uv))
            # This proves the exact source assembly surfaces, not Q3 VIS or a
            # lighting result. Existing live spots are copied into sidecar as-is.
            colors={e['material']:[.7,.8,1.] for e in level['emitters']}
            colors.update({'lights/strip-cyan':[.3,.7,1.], 'lights/strip-amber':[1.,.55,.18]})
            wb,sb,ab=build(base,colors);wa,sa,aa=build(level,colors,outboard=out)
            self.assertEqual(wb['solids'],wa['solids'])
            self.assertEqual(wb['clip_boxes'],wa['clip_boxes'])
            self.assertEqual(wb['start'],wa['start'])
            self.assertEqual(wb['modelNames'],wa['modelNames'])
            self.assertEqual(sb,sa,'Same real tactic sidecar, paint/material names and actor lights')
            self.assertEqual(wb['spotlights'],wa['spotlights'][:-2])
            self.assertEqual(len(wa['spotlights']),len(wb['spotlights'])+2)
            count=lambda data:sum(map(int,re.findall(r'\*MESH_NUMFACES (\d+)',data)))
            self.assertEqual(count(aa)-count(ab),receipt['bakedTriangles'])
            print('Source ASE triangles',count(ab),'->',count(aa),'static Q3 lights',len(wb['spotlights']),'->',len(wa['spotlights']))
            print('Exact unchanged tactical sidecar SHA256',hashlib.sha256(json.dumps(sb,sort_keys=True).encode()).hexdigest())
            print('Actual Scener export receipt',json.dumps(receipt))

if __name__=='__main__':unittest.main()
