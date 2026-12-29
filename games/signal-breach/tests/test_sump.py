"""The actual Sump's terrain, authored reserve, and scoped material package."""
import hashlib,json,re,shutil,sys,tempfile,unittest
from pathlib import Path
from PIL import Image
from test_thermal_clearance import check
from test_campaign import play
from elevation_geometry import legal_edges
BASE=Path(__file__).resolve().parents[1]
ROOT=BASE.parents[1]
DECK=BASE/'environment/flooded-maintenance'
COMMON=ROOT/'resources/industrial-surfaces'
OVERLAY=DECK/'surfaces'
sys.path.insert(0,str(ROOT/'tools/art'))
sys.path.insert(0,str(BASE/'tools'))
from build_sump_water import generate,ROLE,FILE
from level_surface_palette import resolve,pins,read,stage_original_levels
sha=lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()

class Sump(unittest.TestCase):
    def setUp(self):
        self.side=json.loads((DECK/'battlefield.json').read_text())
        self.g=self.side['tactics']
        self.events=json.loads((DECK/'world-events.json').read_text())
    def tile(self,x,z):
        return self.g['tiles'][x+z*self.g['width']]
    def h(self,x,z):
        return self.g['elevation'][x+z*self.g['width']]
    def test_two_distinct_real_reservoirs_and_dry_route(self):
        g=self.g
        self.assertEqual((g['width'],g['height']),(46,42))
        for x,z in ((17,17),(29,17),(18,18),(33,18)):
            self.assertEqual(self.tile(x,z),'~')
        for z in range(17,21):self.assertEqual(self.tile(12,z),'#')
        self.assertEqual([self.h(7,z) for z in (14,13,12)],[0,2,4])
        self.assertEqual([self.h(x,10) for x in (21,22,23)],[4,6,8])
        self.assertEqual([self.h(38,z) for z in (13,14,15,16,17)],[8,6,4,2,0])
        for z in range(13,31):
            for x in (22,23,24):self.assertIn(self.tile(x,z),'.E')
        self.assertFalse(self.events['doors'],'Raised dry pressure bypass is genuinely and permanently open, not a fictional mover')
        self.assertEqual([o['kind'] for o in g['objectives']],['use','rally','use','secure','use','extract'])
        self.assertEqual([r for r in g['roles'] if r=='titan'],['titan'])
        self.assertEqual(sum(w['name'].startswith('duct-') for w in self.events['waves']),5)
        self.assertEqual(sum(w['name'].startswith('region-') for w in self.events['waves']),1)
    def test_real_rendered_props_and_connected_walk(self):
        n,tri,bad=check(DECK)
        self.assertEqual(n,len(list(legal_edges(self.g))))
        self.assertGreater(n,2*sum(t in '.E' for t in self.g['tiles']))
        self.assertGreater(tri,10000)
        self.assertFalse(bool(bad),{k:v[:4] for k,v in bad.items()})
        import collections
        adj=collections.defaultdict(list)
        for a,b in legal_edges(self.g):adj[a].append(b);adj[b].append(a)
        floor={(i%self.g['width'],i//self.g['width']) for i,t in enumerate(self.g['tiles']) if t in '.E'}
        queue=collections.deque([tuple(self.g['units'][0][:2])]);seen=set(queue)
        while queue:
            for dest in adj[queue.popleft()]:
                if dest not in seen:seen.add(dest);queue.append(dest)
        self.assertEqual(seen,floor)
    def test_tiny_procedural_extension_real_stage_and_hash_pins(self):
        registry=json.loads((COMMON/'materials.json').read_text());before=(COMMON/'materials.json').read_bytes(),(COMMON/'provenance.json').read_bytes()
        self.assertNotIn(ROLE,registry)
        with tempfile.TemporaryDirectory() as td:
            out=Path(td);generated=out/'generator'
            expected=generate(generated)
            self.assertEqual((generated/'materials.json').read_bytes(),(OVERLAY/'materials.json').read_bytes())
            # PNG encoder revisions may choose different filters. Pin the
            # checked-in compressed payload AND require identical decoded
            # procedural pixels on each authoring host.
            with Image.open(OVERLAY/FILE)as image,Image.open(generated/FILE)as fresh:
                self.assertEqual((image.mode,image.size),('RGB',(128,128)))
                self.assertEqual((fresh.mode,fresh.size,fresh.tobytes()),(image.mode,image.size,image.tobytes()))
            original=json.loads((OVERLAY/'provenance.json').read_text())
            regenerated=json.loads((generated/'provenance.json').read_text())
            regenerated['outputs'][FILE]['sha256']=original['outputs'][FILE]['sha256']
            self.assertEqual(regenerated,original)
            self.assertLess((OVERLAY/FILE).stat().st_size,128*128*3)
            m,roles,credit=read(OVERLAY,local=True);self.assertEqual(roles,{ROLE:FILE})
            self.assertFalse(credit['sources']);self.assertEqual(credit['outputs'][FILE]['sources'],[])
            self.assertEqual(sha(generated/FILE),expected)
            committed=credit['outputs'][FILE]['sha256'];self.assertEqual(sha(OVERLAY/FILE),committed)
            bound=resolve(self.side['shaders'].values(),COMMON,OVERLAY,COMMON)
            self.assertEqual(self.side['surfacePalette'],'original-overlay-v1')
            self.assertEqual(self.side['surfacePins'],pins(bound))
            self.assertEqual(self.side['bspSHA256'],sha(DECK/'flooded-maintenance.bsp'))
            self.assertEqual({r for r,v in bound.items()if v[-1]=='overlay'},{ROLE})
            dest=out/'app';stage_original_levels(BASE,dest,COMMON,private=True)
            scope=dest/'environment/flooded-maintenance/surfaces'
            clean=scope/'clean-base';base=json.loads((clean/'materials.json').read_text())
            self.assertEqual({r for r in base if '/'in r},{r for r,v in bound.items()if v[-1]=='base'})
            for r in base:
                if '/'in r:self.assertEqual(sha(clean/base[r]),self.side['surfacePins'][r])
            self.assertEqual(sha(scope/FILE),committed)
            stage_original_levels(BASE,dest,COMMON,private=False)
            self.assertFalse(clean.exists());self.assertEqual({p.name for p in scope.iterdir()},{FILE,'materials.json','provenance.json'})
            self.assertEqual(((COMMON/'materials.json').read_bytes(),(COMMON/'provenance.json').read_bytes()),before)
            bad=out/'bad';shutil.copytree(generated,bad)
            provenance=json.loads((bad/'provenance.json').read_text());provenance['outputs'][FILE].pop('generator')
            (bad/'provenance.json').write_text(json.dumps(provenance))
            with self.assertRaisesRegex(ValueError,'procedural provenance'):read(bad,local=True)
            shutil.copyfile(generated/'provenance.json',bad/'provenance.json');(bad/FILE).write_bytes(b'wrong donor')
            with self.assertRaisesRegex(ValueError,'checksum'):read(bad,local=True)
    def test_complete_real_tactical_routes_and_visible_approach(self):
        # The portable native-style policy never forces a camera, teleports,
        # spawns or modifies encounter rules. Every seed must reach the actual
        # upper wet-edge gallery from the accepted route and finish the deck.
        trace=play(DECK,5,True).decode()
        visited=False;wins=0;wide=0
        for line in trace.splitlines():
            if line.startswith('MOVE '):
                _,actor,count,record=line.split(' ',3)
                c=tuple(map(int,record.split(';')[int(count)].split(',')))
                x,z,_=c
                if 10<=z<=12 and (12<=x<=20 or 28<=x<=34) and self.h(x,z)>0:visited=True
            elif line.startswith('seed='):
                self.assertRegex(line,r'outcome=win .*objectives=6/6 .*uses=3 .*dormantSlots=0x0$')
                self.assertTrue(visited,'No genuine upper overlook endpoint in real player route')
                visited=False;wins+=1
            elif line.startswith('footprint seed='):
                self.assertGreater(int(re.search(r'wideSteps=(\d+)',line).group(1)),0)
                self.assertIn('wideProjectiles=0',line);wide+=1
        self.assertEqual((wins,wide),(5,5))

if __name__=='__main__':unittest.main()
