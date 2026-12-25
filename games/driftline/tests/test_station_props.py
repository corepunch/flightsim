"""Public data gate: actual runtime OBJ/UV/normals, source receipt and placements."""
import hashlib
import json
import math
from pathlib import Path
import sys
import unittest
G=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(G/'art'))
from build_interiors import build_drift,outpost,build_ship
from station_props import MODELS,PROCEDURAL_BAKED_ONLY
from station_scener import HERO,SHARED_SCENER
from station_prop_mesh import SCREENS,GALLEY_CHARTS,MESS_CHARTS,CLINIC_CHARTS,TILES,SHARED_STATION_SURFACES
# Exact existing PR 056f94c approved sign-row hashes.
ORIGINAL_SIGN_SHA={'sluice': 'dc689a241885f3008f1897e73e36dd84d3fbf29b20b05a8d114ecdfc6b8c1cc5', 'helix': '783454c13b7b2dc734dbad2387ad9663baa72bd8accd1f231f4569de1059f6eb', 'drift': '0d5ea65c2b573c45f423f097f1e7b1a6749c03950bcac67a1b32deb95fa75cc9', 'freeport': 'd4094b44d98922f65c0ec1c31946c111a25e958a83a65f670a6b34b2bf6a8474', 'ship': 'dea33b5ec74c2890121a4510b0c72a3d3ce0d042e7260ced69c0c674c5e762b5', 'cinder': '64fcc16d26f00b47ace0a26cb9f9151845031decbf8b4385d4db13b2942a89ea'}
def sub(a,b):return tuple(x-y for x,y in zip(a,b))
def dot(a,b):return sum(x*y for x,y in zip(a,b))
def cross(a,b):return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
class StationProps(unittest.TestCase):
 def setUp(self):self.catalog=json.loads((G/'data/station-props.json').read_text())['models']
 def test_real_corners(self):
  self.assertEqual(set(self.catalog),set(MODELS))
  total=0
  for name,row in self.catalog.items():
   pos=[];uv=[];normal=[];faces=[];materials=set()
   p=G/'models/props'/(name+'.obj')
   for line in p.read_text().splitlines():
    a=line.split()
    if not a:continue
    if a[0]=='v':pos.append(tuple(map(float,a[1:])))
    elif a[0]=='vt':uv.append(tuple(map(float,a[1:])))
    elif a[0]=='vn':normal.append(tuple(map(float,a[1:])))
    elif a[0]=='usemtl':materials.add(a[1])
    elif a[0]=='f':faces.append([tuple(int(v)-1 for v in x.split('/'))for x in a[1:]])
   self.assertEqual(set(row['materials']),materials,name)
   self.assertEqual(row['triangles'],len(faces),name)
   self.assertTrue(all(len(v)==6 and .4199<=min(v[3:])<=max(v[3:])<=1.00001 for v in pos),name)
   self.assertLess(min(v[3] for v in pos),.98,name)
   self.assertTrue(any(abs(n[1])<.2 for n in normal),name)
   self.assertTrue(all(abs(dot(n,n)-1)<.0002 for n in normal),name)
   for f in faces:
    self.assertEqual(len(f),3,name)
    a,b,c=(pos[x[0]][:3]for x in f);n=cross(sub(b,a),sub(c,a))
    self.assertGreater(dot(n,n),1e-20,name)
    self.assertGreater(dot(n,tuple(map(sum,zip(*(normal[x[2]]for x in f))))),0,name)
    a,b,c=(uv[x[1]]for x in f);ab=sub(b,a);ac=sub(c,a)
    self.assertGreater(abs(ab[0]*ac[1]-ab[1]*ac[0]),1e-10,name)
   if name in HERO:
    self.assertEqual(row['sourceSHA256'],hashlib.sha256((G/'art'/row['source']).read_bytes()).hexdigest())
    self.assertEqual(len(row['scenerOBJ_SHA256']),64)
   self.assertLessEqual(len(faces),1400 if name in HERO else 1200)
   total+=len(faces)
  # Keep the existing 48-model kit at its original budget. Two installed
  # filter heads reuse one new source mesh, already capped at 1,400 above.
  baked_only={'FilterSeparator',*SHARED_SCENER,*PROCEDURAL_BAKED_ONLY}
  self.assertLess(total-sum(self.catalog[n]['triangles']for n in baked_only),30000)
  for n,row in self.catalog.items():
   self.assertEqual('shadow' in row,n not in baked_only,n)
   if n in SHARED_SCENER:
    self.assertTrue(set(row['materials'])<=TILES|SHARED_STATION_SURFACES.keys(),n)
  registry=json.loads((G.parents[1]/'resources/industrial-surfaces/materials.json').read_text())
  for material,(filename,repeat)in SHARED_STATION_SURFACES.items():
   self.assertEqual(registry[registry['hangar'][material]],filename)
   self.assertGreater(repeat,0)
 def test_independent_purpose_specific_display_charts(self):
  expected={'BridgeConsole':{'NAV'},'CargoLoader':{'PWR'},'ReceivingDeskControls':{'SCAN'},
    'Console':{'PWR','AUX'},'Helm':{'NAV','AUX'},'TradeTerminal':{'CARGO','AUX'},
    'ContractTerminal':{'CONTRACT','CARGO'},'MedConsole':{'MED'},'DeskTerminal':{'SCAN'},
    'LabMonitor':{'MED'},'ClinicalAnalyzer':{'MED'},'HoloTable':{'HOLO'}}
  for name,roles in expected.items():
   material='';uv=[];seen=set()
   for line in (G/'models/props'/(name+'.obj')).read_text().splitlines():
    a=line.split()
    if not a:continue
    if a[0]=='vt':uv.append(tuple(map(float,a[1:])))
    elif a[0]=='usemtl':material=a[1]
    elif a[0]=='f' and material.startswith('PropScreen'):
     xy=[(int(u*2),int((1-v)*4)) for i in a[1:] for u,v in [uv[int(i.split('/')[1])-1]]]
     self.assertEqual(len(set(xy)),1,name)
     x,y=xy[0];seen.add(SCREENS[y*2+x])
   self.assertEqual(seen,roles,name)
  # The foundry's dedicated control display is a distinct original full
  # image, not another navigation/power atlas tile disguised as furnace UI.
  name='FurnaceServicePanel';material='';uv=[];seen=[]
  for line in (G/'models/props'/(name+'.obj')).read_text().splitlines():
   a=line.split()
   if not a:continue
   if a[0]=='vt':uv.append(tuple(map(float,a[1:])))
   elif a[0]=='usemtl':material=a[1]
   elif a[0]=='f' and material.startswith('PropScreen'):
    self.assertEqual(material,'PropScreenFoundry');seen.extend(uv[int(i.split('/')[1])-1] for i in a[1:])
  self.assertTrue(len(seen)>=6)
  self.assertGreater(max(u for u,v in seen)-min(u for u,v in seen),.88)
  self.assertGreater(max(v for u,v in seen)-min(v for u,v in seen),.88)
  self.assertIn('map_Kd ../../textures/prop-screen-foundry.png',(G/'models/props'/(name+'.mtl')).read_text())
  from PIL import Image
  self.assertEqual(Image.open(G/'textures/prop-screen-foundry.png').size,(256,128))
 def test_appliance_specific_uv_charts(self):
  expected={'GalleyWashKit':{'WASH-L','WASH-R'},'GalleyHotLine':{'OVEN-DOOR','COOKER-CONTROL'},
    'GalleyChiller':{'CHILLER-DOOR','CHILLER-ID'},'GalleyMealTray':{'MEAL-ID'},'TrayReturnBadge':{'TRAY-RETURN'}}
  for name,roles in expected.items():
   material='';uv=[];seen=set()
   for line in (G/'models/props'/(name+'.obj')).read_text().splitlines():
    a=line.split()
    if not a:continue
    if a[0]=='vt':uv.append(tuple(map(float,a[1:])))
    elif a[0]=='usemtl':material=a[1]
    elif a[0]=='f' and material=='PropGalley':
     xy=[(int(u*4),int((1-v)*2)) for i in a[1:] for u,v in [uv[int(i.split('/')[1])-1]]]
     self.assertEqual(len(set(xy)),1,name)
     x,y=xy[0];seen.add(GALLEY_CHARTS[y*4+x])
   self.assertEqual(seen,roles,name)
 def test_dining_specific_uv_charts(self):
  expected={'MessTable':{'TABLETOP'},'MessBench':{'CUSHION','SEAT-ID'},
            'MessNotice':{'NOTICE-HEADER','NOTICE-SCHEDULE','NOTICE-RETURN','NOTICE-INFO'},'MessWasteSort':{'RECYCLE'}}
  for name,roles in expected.items():
   material='';uv=[];seen=set()
   for line in (G/'models/props'/(name+'.obj')).read_text().splitlines():
    a=line.split()
    if not a:continue
    if a[0]=='vt':uv.append(tuple(map(float,a[1:])))
    elif a[0]=='usemtl':material=a[1]
    elif a[0]=='f' and material=='PropMess':
     xy=[(int(u*4),int((1-v)*2)) for i in a[1:] for u,v in [uv[int(i.split('/')[1])-1]]]
     self.assertEqual(len(set(xy)),1,name)
     x,y=xy[0];seen.add(MESS_CHARTS[y*4+x])
   self.assertEqual(seen,roles,name)
 def test_clinical_specific_uv_charts(self):
  expected={'ClinicalBed':{'MATTRESS','PILLOW','BED-ID'},'ClinicalHeadwall':{'BEDSIDE'},
            'ClinicalPrepCabinet':{'CABINET-L','CABINET-R','PREP-TOP'},'ClinicalAnalyzer':{'ANALYZER'}}
  for name,roles in expected.items():
   material='';uv=[];seen=set()
   for line in (G/'models/props'/(name+'.obj')).read_text().splitlines():
    a=line.split()
    if not a:continue
    if a[0]=='vt':uv.append(tuple(map(float,a[1:])))
    elif a[0]=='usemtl':material=a[1]
    elif a[0]=='f' and material=='PropClinic':
     xy=[(int(u*4),int((1-v)*2)) for i in a[1:] for u,v in [uv[int(i.split('/')[1])-1]]]
     self.assertEqual(len(set(xy)),1,name)
     x,y=xy[0];seen.add(CLINIC_CHARTS[y*4+x])
   self.assertEqual(seen,roles,name)
 def test_unchanged_world_support_and_inventory(self):
  worlds=[build_drift(),outpost("sluice","andromeda-floor/loading-lane","industrial/ceramic"),outpost("cinder","industrial/grate","industrial/ochre"),outpost("helix","andromeda-floor/pressure","industrial/ceramic"),outpost("freeport","andromeda-floor/loading-lane","industrial/oxide"),build_ship()]
  for w in worlds:
   a=json.loads((G/'maps'/(w.name+'.world.json')).read_text());b=json.loads((G/'maps'/(w.name+'.json')).read_text())
   self.assertEqual(a,w.world_json(),w.name)
   # This separate-model pass never recooks approved WallInk artwork.
   # The runtime typography dimensions are the original data contract, not
   # the current host's Pillow/FreeType metrics.
   actual=w.gameplay()
   self.assertEqual({k:v for k,v in b.items() if k!='props'},{k:v for k,v in actual.items() if k!='props'})
   self.assertEqual([x for x in b['props'] if not x.get('sign')],[x for x in actual['props'] if not x.get('sign')],w.name)
   signs=[x for x in b['props'] if x.get('sign')]
   self.assertEqual(signs,[x for x in actual['props'] if x.get('sign')],w.name)
   # Keep the original route-stencil fixture intact; the process marker on
   # the interior face is additive and has its own wall-coverage check.
   if w.name=='drift':
    # Add station identity to the actual retained lounge wall, reusing
    # existing authored lettering without a new raster or any old route ink.
    mounted=[r for r in signs if r['pos'][2]==75.8008 and r['pos'][0]==25.8]
    self.assertEqual(mounted,[{'mesh':'WallInk','sign':'DRIFT STATION','pos':[25.8,4.52,75.8008],'yaw':3.1415927,'inkSize':[5.1287,.5]},
                              {'mesh':'WallInk','sign':'LOUNGE','pos':[25.8,3.72,75.8008],'yaw':3.1415927,'inkSize':[2.0618,.38]}])
    signs=[r for r in signs if r not in mounted]
    plant=[r for r in signs if r['sign']=='PLANT']
    self.assertEqual(len(plant),1)
    self.assertEqual(plant,[{'mesh':'WallInk','sign':'PLANT','pos':[0,4.5,106.8008],'yaw':3.1415927,'inkSize':[2.9887,.65]}])
    from PIL import Image
    with Image.open(G/'textures/signs_plant.png') as im:
     self.assertEqual(im.size,(446,97));self.assertEqual(im.getchannel('A').getextrema(),(0,255))
    signs=[r for r in signs if r not in plant]
   if w.name=='sluice':
    self.assertEqual(sum(r['sign']=='WATER RECLAIM' for r in signs),1)
    signs=[r for r in signs if r['sign']!='WATER RECLAIM']
   if w.name in ('helix','cinder'):
    # The former exterior square wall was removed for the curved deck.
    # Require the one deliberately relocated stencil on the actual retained
    # south wall, and hash every other completely unchanged route stencil.
    moved=[r for r in signs if r['sign']=='SHIPYARD']
    position={'helix':[15.35,2.55,12.2008],'cinder':[12.8,2.55,10.2008]}[w.name]
    self.assertEqual(moved,[{'mesh':'WallInk','sign':'SHIPYARD','pos':position,'yaw':0.0,'inkSize':[2.6945,.38]}])
    signs=[r for r in signs if r['sign']!='SHIPYARD']
   self.assertEqual(hashlib.sha256(json.dumps(signs,sort_keys=True,separators=(',',':')).encode()).hexdigest(),ORIGINAL_SIGN_SHA[w.name],w.name)
   for p in b['props']:
    if p.get('sign'):continue
    self.assertIn(p['mesh'],self.catalog)
    if self.catalog[p['mesh']]['wallMount']:self.assertIn('wall',p['mount'])
  ship=worlds[-1].gameplay()
  slots=[p for p in ship['props'] if p.get('cargo')]
  self.assertEqual(len(slots),10)
  self.assertTrue(all(p['mesh']=='Crate' and abs(p['pos'][0])==3.2 and p['pos'][1]==.7 for p in slots))
if __name__=='__main__':unittest.main()
