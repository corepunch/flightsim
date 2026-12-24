"""Original metric storage tanks and silos for the industrial skyline.

Shared HPR5 packing and ray visibility; authored geometry, no new pixels.
Smooth analytical normals and developable metre-space cylinder UVs. Both
LODs use the same feet, eaves, crown and visible manifold extents.
"""
import argparse
import json
import math
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from pack_port import Mesh, add, scale, unit
from pack_street_props import GAME
from prop_geometry import cross, dot, sub
from prop_bake import compile_visibility

OUT=GAME/'data/industrial'
MANIFEST=GAME/'data/street-props/decorations.json'
IRON,STEEL,DARK,CONCRETE,GOLD,OXIDE,COATING=5,6,7,10,12,13,15
REPEAT={IRON:.55,STEEL:.30,DARK:.55,CONCRETE:.25,GOLD:.60,OXIDE:.42,COATING:.35}
SPECS={
 'industrialTankLow':dict(radius=9.0,foot=9.45,wall=8.6,roof=10.10,vent=10.65,body=STEEL,roof_slot=COATING,bands=(2.0,4.20,6.40,8.52),cage=False),
 'industrialTankTall':dict(radius=6.5,foot=6.9,wall=13.4,roof=14.45,vent=15.05,body=STEEL,roof_slot=COATING,bands=(2.4,5.25,8.1,10.95,13.32),cage=True),
 'industrialSilo':dict(radius=4.15,foot=4.45,wall=17.6,roof=19.65,vent=20.05,body=STEEL,roof_slot=COATING,bands=(4.5,9.0,13.5,17.50),cage=True),
}


def normal2(d):
    dy,dr=d;return unit((dy,-dr,0))[:2]


class RoundMesh(Mesh):
    def face(self,slot,verts):
        a,b,c=[v[:3] for v in verts[:3]];n=cross(sub(b,a),sub(c,a))
        if dot(n,n)<1e-14:raise ValueError('Degenerate industrial surface')
        if dot(n,tuple(sum(col) for col in zip(*(v[3:6] for v in verts))))<=0:raise ValueError('Reversed industrial surface')
        face=tuple(verts);self.model.add_face(slot,face)
        self.model.occluders(tuple((face[0],face[i-1],face[i]) for i in range(2,len(face))))
        self.points.extend(v[:3] for v in face)

    def lathe(self,slot,rings,count,*,smooth=False,planar=False,reference=None,center=(0,0)):
        """Ordered (height,radius), smooth along circumference; profile arc UV.

        Seams make an integer number of photo repeats, so even the wide
        cylinder remains seamless and the texel scale survives distant LOD.
        """
        if min(r for y,r in rings)<=0:raise ValueError('Lathe requires positive ring radii')
        ref=reference or max(r for y,r in rings)
        repeats=max(1,round(2*math.pi*ref*REPEAT[slot]));wrap=repeats/REPEAT[slot]
        v=[0.]
        for (y,r),(yy,rr) in zip(rings,rings[1:]):v.append(v[-1]+math.hypot(yy-y,rr-r))
        deriv=[normal2((b[0]-a[0],b[1]-a[1])) for a,b in zip(rings,rings[1:])]
        def ring_normal(j,k):
            if not smooth:return deriv[k]
            if j==0:return deriv[0]
            if j==len(rings)-1:return deriv[-1]
            return unit((*map(sum,zip(deriv[j-1],deriv[j])),0))[:2]
        def vertex(j,k,i):
            theta=(i%count)*math.tau/count;c,s=math.cos(theta),math.sin(theta);y,r=rings[j];nr,ny=ring_normal(j,k)
            pos=(center[0]+r*c,y,center[1]+r*s);normal=(c*nr,ny,s*nr)
            uv=(pos[0],pos[2]) if planar else (wrap*i/count,v[j]+rings[0][0])
            return (*pos,*normal,*uv)
        for j in range(len(rings)-1):
            for i in range(count):
                self.face(slot,[vertex(j,j,i),vertex(j+1,j,i),vertex(j+1,j,i+1),vertex(j,j,i+1)])

    def cap(self,slot,y,radius,n,up=True,center=(0,0)):
        norm=(0.,1. if up else -1.,0.);c=(center[0],y,center[1],*norm,*center)
        for i in range(n):
            def v(j):
                t=(j%n)*math.tau/n;x=center[0]+radius*math.cos(t);z=center[1]+radius*math.sin(t)
                return (x,y,z,*norm,x,z)
            self.face(slot,(c,v(i+1),v(i)) if up else (c,v(i),v(i+1)))

    def cylinder(self,slot,y0,y1,radius,count,*,center=(0,0),caps=True):
        self.lathe(slot,[(y0,radius),(y1,radius)],count,center=center)
        if caps:
            self.cap(slot,y0,radius,count,False,center);self.cap(slot,y1,radius,count,True,center)

    def tube(self,slot,path,radius,n):
        """Smooth round pipe along a Y/Z bend, with metric unwrap."""
        length=[0.]
        for a,b in zip(path,path[1:]):length.append(length[-1]+math.sqrt(dot(sub(b,a),sub(b,a))))
        dirs=[unit(sub(b,a)) for a,b in zip(path,path[1:])]
        tangent=[dirs[0]]+[unit(add(a,b)) for a,b in zip(dirs,dirs[1:])]+[dirs[-1]]
        repeats=max(1,round(2*math.pi*radius*REPEAT[slot]));wrap=repeats/REPEAT[slot]
        def v(j,i):
            t=(i%n)*math.tau/n;axis=tangent[j];side=(1.,0.,0.);ring=unit(cross(side,axis))
            normal=add(scale(side,math.cos(t)),scale(ring,math.sin(t)))
            return (*add(path[j],scale(normal,radius)),*normal,wrap*i/n,length[j])
        for j in range(len(path)-1):
            for i in range(n):
                self.face(slot,(v(j,i),v(j+1,i),v(j+1,i+1),v(j,i+1)))


def axial_disk(mesh,slot,x,y,z0,z1,radius,count):
    """Closed short cylinder facing +Z (bolted manway or pipe end)."""
    def v(z,i,cap=None):
        a=(i%count)*math.tau/count;c,s=math.cos(a),math.sin(a);p=(x+radius*c,y+radius*s,z)
        n=(c,s,0.) if cap is None else (0.,0.,cap)
        uv=(i/count*max(1,round(math.tau*radius*REPEAT[slot]))/REPEAT[slot],z) if cap is None else (p[0],p[1])
        return (*p,*n,*uv)
    for i in range(count):
        mesh.face(slot,(v(z0,i),v(z0,i+1),v(z1,i+1),v(z1,i)))
        front=(x,y,z1,0.,0.,1.,x,y);back=(x,y,z0,0.,0.,-1.,x,y)
        mesh.face(slot,(front,v(z1,i,1.),v(z1,i+1,1.)))
        mesh.face(slot,(back,v(z0,i+1,-1.),v(z0,i,-1.)))


def weld(mesh,r,y,count,slot=COATING,width=.14):
    mesh.lathe(slot,[(y-width/2,r-.018),(y-width*.32,r+.065),(y+width*.32,r+.065),(y+width/2,r-.018)],count)


def ladder(mesh,r,h,far,cage):
    # Ladder is a real rail/rung assembly, not black lines on a bitmap.
    z=r+.34;top=h+1.02
    for x in (-.36,.36):mesh.box(GOLD,(x,(top+.24)/2,z),(.075,top-.24,.075))
    step=1.20 if far else .30
    for i in range(int((h-.35)/step)+1):mesh.box(GOLD,(0,.35+i*step,z),(.77,.055,.055))
    for y in ((.7,h-.34) if far else (.7,h*.46,h-.34)):
        for x in (-.36,.36):mesh.box(IRON,(x,y,r+.16),(.12,.12,.43))
    # Small landing fixed to the tank at the rim, with a guard rail.
    mesh.box(IRON,(0,h+.025,r+.25),(1.2,.12,1.10))
    for x in (-.59,.59):
        mesh.box(GOLD,(x,h+.55,r+.68),(.07,1.05,.07))
        mesh.beam(GOLD,(x,h+1.055,r+.10),(x,h+1.055,r+.68),.065)
    mesh.beam(GOLD,(-.59,h+1.055,r+.68),(.59,h+1.055,r+.68),.065)
    if cage:
        for y in ([h*.60] if far else [3.3,*[k for k in (6.2,9.1,12.,14.9) if k<h-.4]]):
            steps=4 if far else 7
            points=[(.58*math.cos(math.pi*i/steps),y,z+.58*math.sin(math.pi*i/steps)) for i in range(steps+1)]
            for a,b in zip(points,points[1:]):mesh.beam(IRON,a,b,.065)
        if not far:
            for x in (-.58,.58):mesh.box(IRON,(x,(h+3.3)*.5,z),(.055,h-3.3,.055))


def manifold(mesh,r,far):
    # Flanged take-off, quarter elbow and ground pipe; the same main shape
    # remains from far, where the fasteners and small valve detail disappear.
    n=6 if far else 10
    x=1.1;y=1.43
    # The outer straight flange meets the actual round shell at this x.
    start=math.sqrt(r*r-x*x)-.12
    path=[(x,y,start),(x,y,r+.67),(x,y-.08,r+1.0),(x,y-.38,r+1.3),(x,.42,r+1.3),(x,.42,r+2.03)]
    if far:path=[path[i] for i in (0,1,3,4,5)]
    mesh.tube(IRON,path,.19,n)
    mesh.tube(COATING,[(x,y,r+.14),(x,y,r+.29)],.29,n)
    mesh.tube(COATING,[(x,.42,r+1.82),(x,.42,r+2.00)],.28,n)
    axial_disk(mesh,COATING,x,.42,r+2.00,r+2.075,.23,n)
    mesh.box(CONCRETE,(x,.15,r+1.55),(.8,.30,1.25))
    mesh.box(IRON,(x,.76,r+1.3),(.45,.44,.45))
    mesh.cylinder(IRON,.95,1.24,.085,n,center=(x,r+1.3))
    # Real horizontal valve handwheel, ring with radial spokes.
    if far:
        mesh.cylinder(OXIDE,1.20,1.26,.28,6,center=(x,r+1.3));return
    wheel_y=1.22;wheel_r=.37;steps=12
    for i in range(steps):
        q=lambda j:(x+wheel_r*math.cos(math.tau*j/steps),wheel_y,r+1.3+wheel_r*math.sin(math.tau*j/steps))
        mesh.beam(OXIDE,q(i),q(i+1),.065)
    for a in range(0,steps,steps//4):mesh.beam(OXIDE,(x,wheel_y,r+1.3),q(a),.045)


def build(name,far):
    p=SPECS[name];r,foot,h,roof,vent=[p[k] for k in ('radius','foot','wall','roof','vent')]
    n=(16 if far else 32) if 'Tank' in name else (12 if far else 24)
    m=RoundMesh(name)
    # Foundation ring and slight plinth bevel, preserving real circular base.
    m.lathe(CONCRETE,[(0,foot-.12),(.12,foot),(.38,foot),(.46,r-.02)],n)
    m.cap(CONCRETE,0,foot-.12,n,False);m.cap(CONCRETE,.46,r-.02,n)
    # Separate painted bands at the base/eaves with proper bevels, not zebra
    # stripes. Broad shell is smooth with exposed joining rims at real levels.
    if name=='industrialTankTall':
        m.lathe(p['body'],[(.44,r),(1.0,r),(h-2.0,r)],n)
        m.lathe(OXIDE,[(h-2.0,r),(h-1.10,r)],n)
        m.lathe(p['body'],[(h-1.10,r),(h-.12,r)],n)
    else:m.lathe(p['body'],[(.44,r),(1.0,r),(h-.12,r)],n)
    m.lathe(COATING,[(.44,r+.035),(.84,r+.035)],n)
    for j,y in enumerate(p['bands']):
        material=OXIDE if j==0 and name=='industrialTankTall' else COATING
        width=.10 if j<len(p['bands'])-1 else .20
        if far:
            # At the skyline LOD a shallow joining rim is one textured strip,
            # not all three bevel faces. Keep the eaves silhouette and actual
            # body geometry; omit intermediate tiny rings below pixel size.
            if j in (0,len(p['bands'])-1):m.lathe(material,[(y-width/2,r+.065),(y+width/2,r+.065)],n)
        else:weld(m,r,y,n,material,width)
    # Conical/swept roof profile; planar projection avoids pinching UVs at
    # the crown. Near/far use identical silhouette-defining radii and heights.
    rings=[(h-.12,r),(h+.12,r-.12)]
    if name=='industrialTankLow':rings.extend([(h+.60,r*.72),(roof-.17,r*.30),(roof,.56)])
    else:rings.extend([(h+(roof-h)*.45,r*.55),(roof,.46)])
    m.lathe(p['roof_slot'],rings,n,smooth=name=='industrialTankLow',planar=True)
    m.cap(p['roof_slot'],roof,rings[-1][1],n)
    m.cylinder(IRON,roof,vent-.16,.23,8 if far else 12)
    m.cylinder(COATING,vent-.16,vent,.42,8 if far else 12)
    ladder(m,r,h,far,p['cage']);manifold(m,r,far)
    # Round flanged maintenance manway, not a fictional pedestrian door.
    x=-1.05;z=math.sqrt(r*r-x*x)+.02;steps=8 if far else 16
    axial_disk(m,IRON,x,.90,z-.09,z+.08,.45,steps)
    axial_disk(m,COATING,x,.90,z+.08,z+.16,.35,steps)
    if not far:
        for i in range(8):
            t=i*math.tau/8;m.box(DARK,(x+.40*math.cos(t),.90+.40*math.sin(t),z+.095),(.064,.064,.035))
    return m


def bounds(mesh):return [[round(fn(p[i] for p in mesh.points),5) for i in range(3)] for fn in (min,max)]


def collision(name,near,far):
    """Conservative round footprint at measured outer radius; not a full box.

    Compound boxes are the existing native collision representation. The
    tank roof is deliberately not walkable, so its envelope reaches the vent.
    Tight separate boxes cover ladder/landing and external manifold.
    """
    p=SPECS[name];foot=p['foot'];r=p['radius'];lo,hi=bounds(near);flo,fhi=bounds(far)
    if any(abs(a-b)>.025 for x,y in ((lo,flo),(hi,fhi)) for a,b in zip(x,y)):raise ValueError(f'LOD envelope changed: {name}, {lo,hi} / {flo,fhi}')
    h=max(hi[1],fhi[1]);half=[max(-lo[0],hi[0],-flo[0],fhi[0]),max(-lo[2],hi[2],-flo[2],fhi[2])]
    # 24 contiguous chord-width strips enclose the true circular foundation.
    solid=[];steps=24
    for i in range(steps):
        a=-foot+2*foot*i/steps;b=-foot+2*foot*(i+1)/steps
        close=0 if a<=0<=b else min(abs(a),abs(b));x=math.sqrt(max(0,foot*foot-close*close))
        solid.append([round(-x,5),0,round(a,5),round(x,5),h,round(b,5)])
    # Main circle already encloses most hardware; protrusions add only tight
    # measured local regions instead of a huge invisible full rectangle.
    solid.extend([[-.66,0,r-.10,.66,min(h,p['wall']+1.10),r+.995],
                  [.65,0,r-.18,1.55,1.77,hi[2]],[-1.53,.25,r-.7,-.57,1.56,r+.28]])
    # Every actual vertex in both LODs must be enclosed by at least one of
    # the compound boxes, allowing only millimetre packing precision.
    for mesh in (near,far):
        for v in mesh.points:
            if not any(all(s[i]-.003<=v[i]<=s[i+3]+.003 for i in range(3)) for s in solid):raise ValueError(f'Uncovered {name} vertex {v}')
    return dict(name=name,half=half,height=h,domain='industrial',pipeline='industrial',solids=solid)


def generate(tool):
    models={};rows=[]
    for name in SPECS:
        near,far=build(name,False),build(name,True)
        row=collision(name,near,far);a,n,nv=near.pack(tool,False);b,f,fv=far.pack(tool,True)
        if not (36<f<1200 and f<n<4500):raise ValueError(f'Industrial LOD budget: {name} {n}/{f}')
        models[name+'.hprop']=b'HPR5'+a+b;rows.append(row)
        print(name,n,f,'triangles',nv,fv,'vertices',bounds(near),'collision',len(row['solids']),flush=True)
    return models,rows


def manifest_rows(current,rows):
    items=[dict(r) for r in current['models']];names={r['name']:i for i,r in enumerate(items)}
    for row in rows:
        name=row['name']
        if name in names:
            i=names[name]
            if items[i].get('pipeline')!='industrial':raise ValueError(f'{name} already belongs to a different source')
            items[i]=dict(id=items[i]['id'],**row)
        else:
            if len(items)>=256:raise ValueError('Decoration IDs exhausted')
            items.append(dict(id=len(items),**row))
    return dict(version=1,models=items)


def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--check',action='store_true');parser.add_argument('--baker',type=Path,help='existing portable visibility tool for cloud preflight')
    args=parser.parse_args()
    with TemporaryDirectory(prefix='harbor-industry-') as work:
        models,rows=generate(args.baker or compile_visibility(work))
    original=json.loads(MANIFEST.read_text());updated=manifest_rows(original,rows)
    if args.check:
        assert original==updated,'Stale industrial collision manifest'
        for name,value in models.items():assert (OUT/name).read_bytes()==value,f'Stale industrial mesh {name}'
    else:
        OUT.mkdir(parents=True,exist_ok=True)
        for name,value in models.items():(OUT/name).write_bytes(value)
        MANIFEST.write_text(json.dumps(updated,indent=2)+'\n')

if __name__=='__main__':main()
