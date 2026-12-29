#!/usr/bin/env python3
"""Choose authentic street-height review cameras for each district's actual address.

Read cooked building faces and navigation centerlines. Eye is on the public
street, target is an actual fitted address facade. Both versions use exactly
these same selected camera coordinates in the game renderer.
"""
from pathlib import Path
from runpy import run_path
import argparse,json,math
import numpy as np
import shapely as geo

root=Path(__file__).resolve().parents[3]
reader=run_path(str(root/'plugins/city/tests/check-district-art.py'))


def cameras(map_dir,recipe):
    definition=json.loads(Path(recipe).read_text());ids=reader['district_styles'](definition)
    prof_by_id={v:k for k,v in ids.items()}
    _,_,rows=reader['read_plan'](map_dir/'buildings.plan')
    nav=json.loads((map_dir/'routes.json').read_text())['navigation']['edges']
    names={q['name'] for q in definition['roads']}
    roads=[r for r in nav if r['name'] in names]
    lines=geo.STRtree([geo.LineString([p[:2] for p in r['points']]) for r in roads])
    shapes=geo.STRtree([geo.union_all([geo.Polygon(r) for r in row[4]['rings']]) for row in rows]);choices={}
    # Prefer representative actual uses, e.g. houses over the particular
    # service office that happens to be next to a villa district.
    preferred={1:{8},2:{8},3:{1},4:{6},5:{0},6:{0},7:{0},8:{0},9:{9},10:{10,11},11:{11,12},12:{1},13:{8,9,10},14:{0,6},15:{6,8,1},16:{0},17:{0},18:{0,1},19:{9},20:{9},21:{10,11},22:{10,11},23:{12,11},24:{12,11},25:{1,10}}
    for idx,(seed,use,floors,art,meta,_) in enumerate(rows):
        if not art or not meta['fronts'] or use in (2,3,4,7):continue
        for a,b,lo,hi in meta['fronts']:
            a,b=np.asarray(a),np.asarray(b);width=np.linalg.norm(b-a)
            if width<4.:continue
            direction=(b-a)/width;out=np.array([direction[1],-direction[0]]);mid=(a+b)*.5
            pos=geo.Point(mid);height=hi-meta['street']
            target_y=meta['street']+min(max(height*.45,1.3),11.)
            for k in lines.query(pos,predicate='dwithin',distance=53.):
                r=roads[k];line=lines.geometries[k];d0=line.project(pos)
                for shift in (-14.,-8.,0.,8.,14.):
                    distance=max(0.,min(line.length,d0+shift))
                    eye=np.asarray(line.interpolate(distance).coords[0]);v=eye-mid;dist=np.linalg.norm(v)
                    if not 8.<=dist<=53. or v@out<.64*dist:continue
                    eye_pos=geo.Point(eye)
                    if shapes.query(eye_pos,predicate='dwithin',distance=.65).size:continue
                    line_of_sight=geo.LineString([eye,mid+out*.4])
                    if shapes.query(line_of_sight,predicate='intersects').size:continue
                    points=np.asarray(r['points']);cum=np.r_[0,np.cumsum(np.linalg.norm(np.diff(points[:,:2],axis=0),axis=1))]
                    ground=float(np.interp(distance,cum,points[:,2]));eye_y=ground+2.2
                    if abs(ground-meta['street'])>4.5:continue
                    wanted=max(width*.8,min(42.,height*.85),14.)
                    angle=math.acos(min(1.,max(-1.,float(v@out/dist))))
                    score=15*(use in preferred.get(art,set()))+min(width,30)*.3+min(floors,8)*.6-abs(dist-wanted)*.33-abs(angle-.34)*7
                    if art in (6,7,8,16,17):score+=30*(meta['style']==3)
                    if art==5:score+=20*(meta['style']==2)
                    if art in (11,23,24):score+=10*(use==12)
                    if art==25:score+=15*(use==1)
                    label=prof_by_id[art]
                    data={'name':label,'seed':seed,'use':use,'floors':floors,'width':round(float(width),3),'road':r['name'],'camera':[round(float(eye[0]),4),round(eye_y,4),round(float(eye[1]),4),round(float(mid[0]),4),round(float(target_y),4),round(float(mid[1]),4)]}
                    if label not in choices or score>choices[label][0]:choices[label]=score,data
    missing=set(ids)-set(choices)
    if missing:raise ValueError(f'No clear surveyed street camera for {sorted(missing)}')
    return [choices[name][1] for name in ids]

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('map',type=Path);p.add_argument('recipe',type=Path);p.add_argument('output',type=Path);args=p.parse_args()
    rows=cameras(args.map,args.recipe);args.output.write_text(json.dumps(rows,indent=2)+'\n')
    for row in rows:print(row['name'],row['road'],row['seed'],row['use'],row['floors'],row['camera'])
