"""Actual clinical BSP, connected raised route and tiny original scoped palette."""
import collections,hashlib,json,sys,tempfile,unittest
from pathlib import Path
from PIL import Image
from test_thermal_clearance import check
from elevation_geometry import legal_edges
BASE=Path(__file__).resolve().parents[1];ROOT=BASE.parents[1]
DECK=BASE/'environment/quarantine-infirmary';COMMON=ROOT/'resources/industrial-surfaces';OVERLAY=DECK/'surfaces'
sys.path.insert(0,str(ROOT/'tools/art'));sys.path.insert(0,str(BASE/'tools'))
from build_infirmary_surfaces import generate,PALETTE
from level_surface_palette import resolve,pins,read,stage_original_levels
sha=lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()

class Infirmary(unittest.TestCase):
 def setUp(self):
  self.side=json.loads((DECK/'battlefield.json').read_text());self.g=self.side['tactics']
  self.events=json.loads((DECK/'world-events.json').read_text())
 def tile(self,x,z):return self.g['tiles'][x+z*self.g['width']]
 def h(self,x,z):return self.g['elevation'][x+z*self.g['width']]
 def test_distinct_clinical_routes_and_stationary_charged_guard(self):
  self.assertEqual((self.g['width'],self.g['height'],self.g['levels']),(46,43,1))
  self.assertEqual([self.h(22,z)for z in (20,19,18,17,16)],[0,2,4,6,8])
  self.assertEqual([self.h(x,7)for x in (11,12,13,14,15)],[0,2,4,6,8])
  self.assertEqual([self.h(x,10)for x in (30,31,32,33,34)],[8,6,4,2,0])
  self.assertEqual((self.h(19,15),self.h(20,15)),(0,8))
  self.assertIn(self.tile(19,15),'.E');self.assertIn(self.tile(20,15),'.E')
  self.assertEqual([r for r in self.g['roles'] if r=='prism'],['prism'])
  prism=self.g['roles'].index('prism')
  self.assertEqual(self.g['units'][prism][:3],[23,5,0])
  self.assertFalse(any(self.g['units'][prism][:3] in cells for cells in self.g['encounters']))
  self.assertEqual(self.g['objectives'][2],{'kind':'secure','label':'Clear the observation ward','target':prism})
  self.assertEqual([o['kind']for o in self.g['objectives']],['use','use','secure','rally','use','extract'])
  self.assertEqual(self.g['exit'],[18,34,0])
  self.assertEqual(sum(w['name'].startswith('duct-') for w in self.events['waves']),5)
  self.assertFalse(self.events['doors'],'Raised hatch is a real closed extraction endpoint, not fake moving geometry')
 def test_actual_props_and_connected_walk(self):
  n,tri,bad=check(DECK);w=self.g['width'];floor={(i%w,i//w)for i,t in enumerate(self.g['tiles'])if t in '.E'}
  self.assertEqual(n,len(list(legal_edges(self.g))));self.assertGreater(n,2*len(floor));self.assertGreater(tri,10000)
  self.assertFalse(bool(bad),{k:v[:4]for k,v in bad.items()})
  adj=collections.defaultdict(list)
  for a,b in legal_edges(self.g):adj[a].append(b);adj[b].append(a)
  queue=collections.deque([tuple(self.g['units'][0][:2])]);seen=set(queue)
  while queue:
   for c in adj[queue.popleft()]:
    if c not in seen:seen.add(c);queue.append(c)
  self.assertEqual(seen,floor)
 def test_tiny_original_overlay_and_normal_private_stage(self):
  shared=((COMMON/'materials.json').read_bytes(),(COMMON/'provenance.json').read_bytes())
  roles={role:data[0]for role,data in PALETTE.items()}
  self.assertFalse(set(roles)&set(json.loads(shared[0])))
  m,declared,provenance=read(OVERLAY,local=True);self.assertEqual(declared,roles);self.assertFalse(provenance['sources'])
  with tempfile.TemporaryDirectory()as tmp:
   generated=Path(tmp)/'fresh';generate(generated)
   self.assertEqual((generated/'materials.json').read_bytes(),(OVERLAY/'materials.json').read_bytes())
   for role,name in roles.items():
    with Image.open(OVERLAY/name)as old,Image.open(generated/name)as new:
     self.assertEqual((old.mode,old.size),('RGB',(128,128)))
     self.assertEqual((new.mode,new.size,new.tobytes()),(old.mode,old.size,old.tobytes()))
    self.assertLess((OVERLAY/name).stat().st_size,128*128*3)
    self.assertEqual(sha(OVERLAY/name),provenance['outputs'][name]['sha256'])
    self.assertEqual(provenance['outputs'][name]['sources'],[])
   bound=resolve(self.side['shaders'].values(),COMMON,OVERLAY,COMMON)
   self.assertEqual({r for r,v in bound.items()if v[-1]=='overlay'},set(roles))
   self.assertEqual(self.side['surfacePins'],pins(bound));self.assertEqual(self.side['bspSHA256'],sha(DECK/'quarantine-infirmary.bsp'))
   dest=Path(tmp)/'app';stage_original_levels(BASE,dest,COMMON,private=True)
   scope=dest/'environment/quarantine-infirmary/surfaces';clean=scope/'clean-base'
   base=json.loads((clean/'materials.json').read_text())
   self.assertEqual({r for r in base if '/'in r},{r for r,v in bound.items()if v[-1]=='base'})
   for role,name in roles.items():self.assertEqual(sha(scope/name),self.side['surfacePins'][role])
   for role,name in base.items():
    if '/'in role:self.assertEqual(sha(clean/name),self.side['surfacePins'][role])
   stage_original_levels(BASE,dest,COMMON,private=False)
   self.assertFalse(clean.exists());self.assertEqual({p.name for p in scope.iterdir()},set(roles.values())|{'materials.json','provenance.json'})
   self.assertEqual(((COMMON/'materials.json').read_bytes(),(COMMON/'provenance.json').read_bytes()),shared)
if __name__=='__main__':unittest.main()
