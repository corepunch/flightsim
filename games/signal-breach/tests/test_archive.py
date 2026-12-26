"""Original archive route, exact supported prop sweeps and tiny scoped model textures."""
import collections,hashlib,json,sys,tempfile,unittest
from pathlib import Path
from PIL import Image
from test_thermal_clearance import check
from elevation_geometry import legal_edges
BASE=Path(__file__).resolve().parents[1];ROOT=BASE.parents[1]
DECK=BASE/'environment/memory-archive';COMMON=ROOT/'resources/industrial-surfaces';OVERLAY=DECK/'surfaces'
sys.path[:0]=[str(ROOT/'tools/art'),str(BASE/'tools')]
from build_archive_surfaces import generate,PALETTE
from level_surface_palette import resolve,pins,read,stage_original_levels
sha=lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()
class Archive(unittest.TestCase):
 def setUp(self):
  self.side=json.loads((DECK/'battlefield.json').read_text());self.g=self.side['tactics'];self.events=json.loads((DECK/'world-events.json').read_text())
 def tile(self,x,z):return self.g['tiles'][x+z*self.g['width']]
 def h(self,x,z):return self.g['elevation'][x+z*self.g['width']]
 def test_distinct_raised_vault_recess_and_mixed_enemy_slots(self):
  self.assertEqual((self.g['width'],self.g['height'],self.g['levels']),(52,46,1))
  self.assertEqual([self.h(43,z) for z in range(6,14)],[8,6,4,4,4,4,6,8])
  self.assertEqual([self.h(x,10)for x in range(15,20)],[0,2,4,6,8])
  self.assertEqual([self.h(24,z)for z in range(13,18)],[8,6,4,2,0])
  self.assertEqual([self.h(43,z)for z in range(15,20)],[8,6,4,2,0])
  for x in (41,45):
   for z in (7,12):self.assertEqual(self.tile(x,z),'C') # real low guards
  self.assertEqual(self.tile(43,9),'.');self.assertEqual(self.h(43,9),4)
  self.assertEqual({r for r in self.g['roles'] if r},{'crawler','skitter','prism','titan'})
  ti=self.g['roles'].index('titan');pr=self.g['roles'].index('prism')
  self.assertEqual(self.g['units'][ti][:3],[25,27,0]);self.assertEqual(self.g['units'][pr][:3],[28,5,0])
  self.assertTrue(any([25,27,0] in cells for cells in self.g['encounters']))
  self.assertFalse(any([28,5,0] in cells for cells in self.g['encounters']))
  self.assertEqual([o['kind']for o in self.g['objectives']],['use','secure','use','secure','rally','extract'])
  self.assertEqual((self.g['objectives'][1]['target'],self.g['objectives'][3]['target']),(pr,ti))
  self.assertEqual(len({tuple(d)for d in self.g['destinations']}),6)
  self.assertEqual(self.g['exit'],[27,41,0]);self.assertTrue(any([31,41,0] in cells for cells in self.g['encounters']))
  self.assertEqual(sum(w['name'].startswith('duct-') for w in self.events['waves']),6)
  self.assertEqual(sum(w['name'].startswith('region-') for w in self.events['waves']),1)
  self.assertFalse(self.events['doors'],'Only physical permanent passages, not a fictional moving exit')
 def test_actual_props_and_connected_walk(self):
  n,tri,bad=check(DECK);w=self.g['width'];floor={(i%w,i//w)for i,t in enumerate(self.g['tiles'])if t in '.E'}
  self.assertEqual(n,len(list(legal_edges(self.g))));self.assertGreater(n,2*len(floor));self.assertGreater(tri,10000)
  self.assertFalse(bool(bad),{k:v[:4] for k,v in bad.items()})
  adj=collections.defaultdict(list)
  for a,b in legal_edges(self.g):adj[a].append(b);adj[b].append(a)
  queue=collections.deque([tuple(self.g['units'][0][:2])]);seen=set(queue)
  while queue:
   for c in adj[queue.popleft()]:
    if c not in seen:seen.add(c);queue.append(c)
  self.assertEqual(seen,floor)
 def test_original_small_rack_surfaces_scoped_staging(self):
  shared=((COMMON/'materials.json').read_bytes(),(COMMON/'provenance.json').read_bytes())
  roles={role:data[0]for role,data in PALETTE.items()};roles.update({'archive/rack-face':'archive-rack-face.png','archive/rack-top':'archive-rack-top.png'})
  expected={r:(64,128) if r.endswith('rack-face') else (64,64) if r.endswith('rack-top') else (128,128) for r in roles}
  self.assertFalse(set(roles)&set(json.loads(shared[0])))
  m,declared,provenance=read(OVERLAY,local=True);self.assertEqual(declared,roles);self.assertFalse(provenance['sources'])
  with tempfile.TemporaryDirectory()as tmp:
   generated=Path(tmp)/'fresh';generate(generated)
   self.assertEqual((generated/'materials.json').read_bytes(),(OVERLAY/'materials.json').read_bytes())
   for role,name in roles.items():
    with Image.open(OVERLAY/name)as old,Image.open(generated/name)as new:
     self.assertEqual((old.mode,old.size),('RGB',expected[role]));self.assertEqual((new.mode,new.size,new.tobytes()),(old.mode,old.size,old.tobytes()))
    self.assertLess((OVERLAY/name).stat().st_size,128*128*3)
    self.assertEqual(sha(OVERLAY/name),provenance['outputs'][name]['sha256']);self.assertEqual(provenance['outputs'][name]['sources'],[])
   bound=resolve(self.side['shaders'].values(),COMMON,OVERLAY,COMMON)
   self.assertEqual({r for r,v in bound.items()if v[-1]=='overlay'},set(roles))
   self.assertEqual(self.side['surfacePins'],pins(bound));self.assertEqual(self.side['bspSHA256'],sha(DECK/'memory-archive.bsp'))
   for role in ('archive/rack-face','archive/rack-top'):
    [alias]=[k for k,v in self.side['shaders'].items()if v==role]
    self.assertEqual(self.side['propPaint'][alias],[0xffffff,False]) # vertex-lit fitted static model, not an extra renderer
   dest=Path(tmp)/'app';stage_original_levels(BASE,dest,COMMON,private=True)
   scope=dest/'environment/memory-archive/surfaces';clean=scope/'clean-base'
   base=json.loads((clean/'materials.json').read_text())
   self.assertEqual({r for r in base if '/'in r},{r for r,v in bound.items()if v[-1]=='base'})
   for role,name in roles.items():self.assertEqual(sha(scope/name),self.side['surfacePins'][role])
   for role,name in base.items():
    if '/'in role:self.assertEqual(sha(clean/name),self.side['surfacePins'][role])
   stage_original_levels(BASE,dest,COMMON,private=False)
   self.assertFalse(clean.exists());self.assertEqual({p.name for p in scope.iterdir()},set(roles.values())|{'materials.json','provenance.json'})
   self.assertEqual(((COMMON/'materials.json').read_bytes(),(COMMON/'provenance.json').read_bytes()),shared)
if __name__=='__main__':unittest.main()
