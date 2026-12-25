#!/usr/bin/env python3
"""Find ordinary street eyes with real line of sight to the supported skyline."""
import argparse,json,math,struct,zlib
from pathlib import Path
import numpy as np
import shapely as geo
from shapely import LineString,Point

def load(p):
    layout=json.loads((p/'layout.json').read_text());routes=json.loads((p/'routes.json').read_text())
    pts=np.unique(np.array([q for walk in routes['walks']for q in walk],dtype=float),axis=0)
    t=(p/'terrain.plan').read_bytes();_,x,z,l=struct.unpack_from('<4siiI',t);o=16+4*(-x*2//100)**2;raw=zlib.decompress(t[o:o+l],-15);n=int(math.sqrt(len(raw)/2));field=np.frombuffer(raw,'<i2').reshape(n,n)
    def elev(a):
        u,v=(np.asarray(a)-[x,z])/5;i,j=np.floor([u,v]).astype(int);u-=i;v-=j;h=field[j,i];b=field[j+1,i];c=field[j,i+1];d=field[j+1,i+1];return (h+(c-h)*u+(b-h)*v if u+v<=1 else d+(b-d)*(1-u)+(c-d)*(1-v))*.01
    solids=[];data=(p/'buildings.bin').read_bytes();cnt=struct.unpack_from('<I',data,4)[0];o=8
    for _ in range(cnt):
        lo,hi,c=struct.unpack_from('<ffH',data,o);o+=10
        for _ in range(c):
            k=struct.unpack_from('<H',data,o)[0];o+=2;coords=np.frombuffer(data,'<f4',k*2,o).reshape(-1,2);o+=8*k
            poly=geo.Polygon(coords);poly=geo.make_valid(poly)if not poly.is_valid else poly;solids.append((poly,lo,hi))
    assert o==len(data)
    # Existing elevated rail deck/coach envelope; conservative sampled view
    # occluder across the actual elevated track corridor, not physical geometry.
    rail=json.loads((p/'elevated-rail.json').read_text());track=LineString(rail['tracks'][0]['points']);x0,_,x1,_=track.bounds
    solids.append((geo.box(x0,-7.2,x1,7.2),rail['height']-1.6,rail['height']+4.0));tree=geo.STRtree([p[0]for p in solids])
    return layout,pts,elev,solids,tree

def candidates(p,targets):
    layout,pts,elev,solids,tree=load(p)
    result=[]
    for spec in layout['landmarks']:
        name=spec['id']
        if name not in targets:continue
        base=np.array(spec['base']);centre=(base[:2]+base[2:])*.5;g=elev(centre);h=spec['crest']-g
        parts=spec['parts'];selected=[r for r in parts if r['id']in targets[name]];assert len(selected)==len(targets[name]);probes=[]
        for part in selected:
            bb=np.array(part['bounds']);src=(bb[:2]+bb[2:])*.5;low,high=part['bottom'],part['top']
            # Skip only the intended occluding solid itself; its own base and
            # other roof/support volumes still occlude line of sight.
            owner=[i for i in tree.query(Point(src),predicate='intersects')if abs(solids[i][1]-low)<.015 and abs(solids[i][2]-high)<.015 and np.max(np.abs(np.array(solids[i][0].bounds)-bb))<.035];assert len(owner)==1,(name,part,owner)
            for k in (.35,.62,.9):probes.append((src,low+(high-low)*k,owner[0]))
        def visible(eye,ey,target,ty,owner):
            line=LineString([eye,target]);length=line.length
            for i in tree.query(line,predicate='intersects'):
                if i==owner:continue
                poly,lo,hi=solids[i];delta=ty-ey
                if hi<min(ey,ty)or lo>max(ey,ty):continue
                overlap=line.intersection(poly);coords=geo.get_coordinates(overlap)
                if len(coords)==0:continue
                dr=(target-eye)/length;t=(coords-eye)@dr/length;a,b=min(t),max(t);l,u=sorted((ey+a*delta,ey+b*delta))
                if min(hi,u)-max(lo,l)>-.02 and a<.99 and b>.005:return False
            return True
        delta=pts-centre;dist=np.linalg.norm(delta,axis=1);desired=max(20,h*1.1,np.linalg.norm(base[2:]-base[:2])*.9);inds=np.flatnonzero((dist>max(12,desired*.62))&(dist<desired*1.8))
        # Prefer natural eyes near crosswalks / exterior routes, and enough room
        # to contain the entire architectural massing without an extreme lens.
        trypts=inds[np.argsort(abs(np.log(dist[inds]/desired)))][:1500];winners=[]
        for i in trypts:
            eye=pts[i];ey=elev(eye)+1.7
            if base[0]-1<=eye[0]<=base[2]+1 and base[1]-1<=eye[1]<=base[3]+1:continue
            point=Point(eye).buffer(.50)
            if any(solids[j][1]-.1<=ey<=solids[j][2]+.1 for j in tree.query(point,predicate='intersects')):continue
            if name=='civic-offices' and eye[1]<9.5:continue
            visible_probes=[visible(eye,ey,p,py,owner)for p,py,owner in probes]
            # Every separate tower/pavilion must have a visible high probe.
            if not all(any(visible_probes[j:j+3]) for j in range(0,len(probes),3)):continue
            score=sum(visible_probes)*3.0-abs(math.log(dist[i]/desired))*1.6
            winners.append((score,eye.tolist(),ey,visible_probes))
        winners.sort(reverse=True);picked=[]
        for item in winners:
            _,eye,_,_=item
            if any(math.dist(eye,z[1])<10 for z in picked):continue
            picked.append(item)
            if len(picked)==4:break
        result.append({'id':name,'crest':spec['crest'],'baseRoof':spec['baseRoof'],'target':[round(centre[0],3),round(g+h*.50,3),round(centre[1],3)],'eyes':[{'point':eye,'score':round(score,3),'eyeHeight':round(ey,3),'visibleSamples':sum(v),'totalSamples':len(v)} for score,eye,ey,v in picked]})
    return result
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('map',type=Path);a=p.parse_args();print(json.dumps(candidates(a.map,{'civic-offices':['clock-crown'],'palace-theatre-house':['vertical-marquee'],'fortune-exchange':['exchange-rotunda','eastern-pavilion'],'twin-skyline':['west-crown','east-crown'],'ocean-needle':['upper-shaft','spire'],'ocean-terrace':['roof-gallery','eastern-stair-tower'],'azure-palace':['waterfront-mansard','eastern-turret']}),indent=2))
