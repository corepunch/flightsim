#!/usr/bin/env python3
"""Packed original industrial assets, composed solids and compound geometry."""
from pathlib import Path
import sys
import json
import math
import struct
import unittest
from types import SimpleNamespace
import numpy as np
import shapely as geo

TOOLS=Path(__file__).resolve().parents[1]/'tools'
sys.path[:0]=[str(TOOLS),str(TOOLS/'props')]
from pack_industrial import SPECS,REPEAT,build,collision,OUT,MANIFEST
from pack_street_props import decoration_models,FOCUSED
from city.industrial_yards import prepare,attach_surfaces,furnish,ACCESS
from city.survey import Survey
from city.decorations import prop_outline,catalog
from city.streets.driveways import driveway_ramps


def decode(path):
    data=path.read_bytes();assert data[:4]==b'HPR5';o=4;out=[]
    while o<len(data):
        nv,ng=struct.unpack_from('<II',data,o);o+=8;groups=list(struct.iter_unpack('<II',data[o:o+8*ng]));o+=8*ng
        vertices=np.frombuffer(data,dtype='<f4',count=nv*8,offset=o).reshape(nv,8).astype(float);o+=32*nv
        faces=[];slots=[]
        for slot,n in groups:
            assert n>0 and n%3==0
            idx=np.frombuffer(data,dtype='<u2',count=n,offset=o).reshape(-1,3).astype(int);o+=2*n
            faces.extend(idx);slots.extend([slot]*len(idx))
        ao=np.frombuffer(data,dtype='u1',count=nv,offset=o).copy();o=(o+nv+3)&~3
        out.append((vertices,np.array(faces),np.array(slots),ao))
    assert o==len(data) and len(out)==2
    return out


class Landmarks(unittest.TestCase):
    def test_packed_geometry(self):
        rows={r['name']:r for r in json.loads(MANIFEST.read_text())['models']}
        self.assertEqual(set(SPECS),set(decoration_models('industrial')))
        self.assertTrue(set(SPECS).isdisjoint(FOCUSED))
        self.assertEqual({p.stem for p in OUT.glob('*.hprop')},set(SPECS))
        for name,spec in SPECS.items():
            row=rows[name];n,f=decode(OUT/(name+'.hprop'));counts=[len(n[1]),len(f[1])]
            self.assertTrue(36<counts[1]<1200 and counts[1]<counts[0]<4500,(name,counts))
            self.assertEqual({k:v for k,v in row.items() if k!='id'},collision(name,build(name,False),build(name,True)))
            for i,(v,tri,slots,ao) in enumerate((n,f)):
                self.assertTrue(np.isfinite(v).all());self.assertTrue((tri<len(v)).all());self.assertTrue(set(slots)<=set(REPEAT) and {5,6,10,12,13,15}<=set(slots))
                self.assertLess(float(np.max(abs(np.linalg.norm(v[:,3:6],axis=1)-1))),1e-5)
                xyz=v[tri,:3];cross=np.cross(xyz[:,1]-xyz[:,0],xyz[:,2]-xyz[:,0]);self.assertTrue((np.linalg.norm(cross,axis=1)>1e-7).all())
                self.assertTrue((np.sum(cross*v[tri,3:6].sum(axis=1),axis=1)>0).all(),name)
                self.assertLess(int(ao.min()),int(ao.max()));self.assertGreaterEqual(int(ao.max()),235)
                radii=np.linalg.norm(v[:,[0,2]],axis=1);body=(abs(radii-spec['radius'])<1e-4)&(v[:,1]>.9)&(v[:,1]<spec['wall']-.05)&(abs(v[:,4])<1e-5)
                self.assertGreaterEqual(body.sum(),12)
                self.assertTrue((np.sum(v[body][:,[0,2]]*v[body][:,[3,5]],axis=1)>spec['radius']-.001).all())
                # Actual seam pairs, same position and normal, differ by an
                # integral number of the original photo tile repeats.
                seam=(abs(v[:,0]-spec['radius'])<1e-4)&(abs(v[:,2])<1e-4)&(abs(v[:,3]-1)<1e-4)&(abs(v[:,4])<1e-5)
                found=0
                for y in np.unique(v[seam,1]):
                    uv=v[seam&(v[:,1]==y),6]
                    if len(uv)>=2 and uv.max()-uv.min()>.1:
                        # Group may contain base/trim material seams too; test
                        # body slot only using actual triangle membership.
                        body_ids=np.unique(tri[slots==6]);vv=v[body_ids];mask=(abs(vv[:,0]-spec['radius'])<1e-4)&(abs(vv[:,2])<1e-4)&(abs(vv[:,3]-1)<1e-4)&(abs(vv[:,4])<1e-5)&(vv[:,1]==y)
                        u=vv[mask,6]
                        if len(u)>=2 and u.max()-u.min()>.1:
                            repeat=(u.max()-u.min())*REPEAT[6];self.assertAlmostEqual(repeat,round(repeat),places=4);found+=1
                self.assertGreaterEqual(found,1)
                self.assertEqual(len(row['solids']),27);self.assertLessEqual(max(*row['half'],row['height']),24)
                # Exact source and packed shape agreement to float precision.
                source=build(name,bool(i));actual=v[:,:3]
                for x,y,z in actual:
                    self.assertTrue(any(b[0]-.003<=x<=b[3]+.003 and b[1]-.003<=y<=b[4]+.003 and b[2]-.003<=z<=b[5]+.003 for b in row['solids']),name)
                np.testing.assert_allclose(actual.min(0),np.min(source.points,axis=0),atol=2e-5)
                np.testing.assert_allclose(actual.max(0),np.max(source.points,axis=0),atol=2e-5)
            circular=geo.union_all([geo.box(b[0],b[2],b[3],b[5]) for b in row['solids'][:24]])
            exact=geo.Point(0,0).buffer(spec['foot'],quad_segs=64)
            self.assertGreater(circular.area,exact.area);self.assertLess(circular.area/exact.area,1.08)
            self.assertFalse(circular.covers(geo.Point(spec['foot']*.95,-spec['foot']*.95)))
            print(name,counts,'triangles, collision outer area +%.2f%%'%((circular.area/exact.area-1)*100))

    def test_compounds(self):
        for kind,w,d,expected in [('tankFarm',52,64,{'industrialTankLow':1,'industrialTankTall':1}),('siloPlant',40,50,{'industrialSilo':3})]:
            s=Survey(200);s.set_buildings([(geo.box(w/2+5,18,w/2+25,45),dict(building='industrial'))]);s.public_parks=[];s.transport=SimpleNamespace(ground_reserve=geo.Polygon())
            s.private_driveways=[];s.entrance_paths=[];s.waterfront_props=[];s.decorations=[]
            road=geo.box(-100,-7.5,100,7.5);walk=geo.box(-100,7.5,100,9.5);city=SimpleNamespace(elevation=lambda at:0.)
            p=dict(seed=37,roads=[dict(name='Wharf',profile='freight',points=[[-100,0],[100,0]])],profiles={'freight':dict(width=15)},
                autoDistricts={'West Port':dict(bounds=[-90,10,90,90])},industrialYards=[dict(id='plant',kind=kind,district='West Port',street='Wharf',points=[[-w/2,14],[w/2,14],[w/2,14+d],[-w/2,14+d]],access=[[0,7],[0,19]])])
            ys=prepare(p,s,road,walk,[],city);attach_surfaces(s,road,walk,geo.Polygon(),ys);a,b,paint,stats=furnish(p,s,road,walk,[],[],geo.Polygon(),city,ys)
            self.assertEqual(len(driveway_ramps(road,walk,s)),2)
            model_counts={k:v for k,v in stats['plant']['models'].items() if k in SPECS};self.assertEqual(model_counts,expected)
            hulls=[prop_outline(q,catalog()) for q in a+b]
            self.assertTrue(all(ys[0].area.covers(h) and h.disjoint(ys[0].clear) for h in hulls))
            self.assertTrue(all(h.disjoint(q) for i,h in enumerate(hulls) for q in hulls[i+1:]))
            self.assertEqual(len([b for b,k in s.cover if k=='yard']),1)

if __name__=='__main__':unittest.main()
