"""Cook actual original Scener OBJ exports with Harbor's chart and paint bake.

No fallback geometry: the hard-surface hero assemblies come from editable
Scener parts. The shared Harbor reader, lathe unwrapping, deterministic
object-space paint and 192-ray visibility are the production path.
"""
from collections import defaultdict
from pathlib import Path
from math import ceil,sqrt,isfinite
import sys,struct,subprocess,random,hashlib,json
from PIL import Image,ImageDraw,ImageFilter,ImageChops,ImageFont
from station_prop_mesh import Mesh,atlas_uv,body_uv,detail_uv,label_uv,screen_uv,galley_uv,mess_uv,clinic_uv,TILES,TILE_METRES,SHARED_STATION_SURFACES
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'plugins/city/tools/props'))
from prop_geometry import objects,islands,turned,faceted_panels,cross,dot,sub,unit
HERO=('BridgeConsole','CargoLoader','Crane','CryoCanister','ReceivingDeskControls','GalleyWashKit','GalleyDishRack','GalleyHotLine','GalleyCookware','GalleyChiller','GalleyMealTray','GalleyTrayStack','MessTable','MessBench','MessNotice','MessWasteSort','ClinicalBed','ClinicalHeadwall','ClinicalPrepCabinet','ClinicalAnalyzer','FurnaceCrucible','FurnaceServicePanel','FilterSeparator','OrbitalDish','RadiatorWing','ObservationCounter','ObservationSeat')
SHARED_SCENER=frozenset(('OrbitalDish','RadiatorWing','ObservationCounter','ObservationSeat'))
PIXELS=512
def geometric(tri):
    a,b,c=(v[0] for v in tri)
    return cross(sub(b,a),sub(c,a))
def valid(tri):
    n=geometric(tri)
    return dot(n,n)>1e-20
def area_uv(t):
    a,b,c=(x[2] for x in t)
    return abs((b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]))
def special(mesh,name,faces,*,full_lens=False):
    mat,role=name.split('_',1)
    if mat not in ('PropPanel','PropGalley','PropMess','PropClinic','PropLabel','PropDetail','PropScreen','PropScreenFoundry','PropHazard','Light','LightAmber','LightMagenta'):return faces
    expected=(0,1,0) if mat in ('PropMess','PropClinic') and role.endswith('_top') else (-1,0,0) if role.startswith('FREIGHT-L') or 'left-side' in role else (1,0,0) if 'side' in role else (0,0,1)
    front=[];rest=[]
    for tri in faces:
        n=unit(geometric(tri))
        (front if dot(n,expected)>.7 else rest).append(tri)
    if not front:raise ValueError(f'{name}: intended lens/chart face absent')
    n=unit(tuple(map(sum,zip(*(unit(geometric(t)) for t in front)))))
    u=unit(cross((0,0,-1) if expected==(0,1,0) else (0,1,0),n));v=cross(n,u)
    coords=[(dot(p,u),dot(p,v))for tri in front for p,_,_ in tri]
    a,b=map(min,zip(*coords));c,d=map(max,zip(*coords))
    def uv(p):
        x=(dot(p,u)-a)/(c-a);y=(dot(p,v)-b)/(d-b)
        if mat=='PropPanel':return body_uv(role.split('_')[0],x,y)
        if mat=='PropGalley':return galley_uv(role.split('_')[0],x,y)
        if mat=='PropMess':return mess_uv(role.split('_')[0],x,y)
        if mat=='PropClinic':return clinic_uv(role.split('_')[0],x,y)
        if mat=='PropDetail':return detail_uv(role.split('_')[0],x,y)
        if mat=='PropLabel':return label_uv(role.split('_')[0],x,y)
        if mat=='PropScreenFoundry':return (4+248*x)/256,(4+120*y)/128
        if mat=='PropScreen':return screen_uv('MED' if 'medical' in role else 'SCAN' if 'scan' in role else 'PWR' if 'control' in role else 'NAV',x,y)
        return (x,y) if full_lens and mat=='Light' else atlas_uv(mat,x,y)
    for tri in front:
        mesh.groups[mat].append(tuple((p,n,uv(p))for p,n,_ in tri))
    return rest
def read_export(path,*,full_lens=False):
    mesh=Mesh(path.stem);charts=[];raw=0;removed=0
    for name,color,faces in objects(path):
        raw+=len(faces);all_faces=faces;faces=[t for t in faces if valid(t)];removed+=len(all_faces)-len(faces)
        if not faces:continue
        material,role=name.split('_',1)
        for t in faces:
            n=geometric(t)
            assert all(isfinite(a) for p,r,uv in t for a in (*p,*r,*uv)),name
            assert dot(n,tuple(map(sum,zip(*(x[1] for x in t)))))>0,name
        leftover=special(mesh,name,faces,full_lens=full_lens) if not role.startswith('turned') else faces
        if not leftover:continue
        # The canonical Harbor lathe cooker handles caps, measured metric
        # ring charts and hard/smooth normals from Scener's surface.
        groups=turned(all_faces,smooth_profile=role.startswith('turnedSmooth')) if role.startswith('turned') else faceted_panels(leftover) if role=='mast_column' else islands(leftover)
        for chart in groups:
            chart=[tuple(t)for t in chart if valid(t)]
            if not chart:continue
            if any(area_uv(t)<1e-12 for t in chart):
                raise ValueError(f'{name}: collapsed canonical chart, revise BLK')
            area=sum(sqrt(dot(geometric(t),geometric(t))) for t in chart)
            uvarea=sum(area_uv(t) for t in chart)
            relative=sqrt(area/uvarea)
            # Original primitive UVs are metric. If a complex modifier
            # changes the net area, apply one uniform physical-scale factor.
            u0,v0=map(min,zip(*(uv for tri in chart for _,_,uv in tri)))
            scaled=[tuple((p,tuple(unit(n)),((uv[0]-u0)*relative,(uv[1]-v0)*relative)) for p,n,uv in tri)for tri in chart]
            charts.append({'name':name,'role':material,'rgb':color,'faces':scaled})
    if not charts:raise ValueError(path)
    return mesh,charts,raw,removed
def layout(charts,density):
    # Conservative rectangle packing of real connected UV nets, six-pixel
    # gaps for the shared Harbor C++ baker's own three-pixel padding.
    spaces=[];placements={}
    dims=[]
    for i,c in enumerate(charts):
        u,v=map(max,zip(*(uv for t in c['faces'] for _,_,uv in t)))
        w=max(2,ceil(u*density))+8;h=max(2,ceil(v*density))+8
        dims.append((i,w,h))
    for i,w,h in sorted(dims,key=lambda a:(max(a[1:]),a[1]*a[2]),reverse=True):
        if max(w,h)>PIXELS: return None
        options=[]
        for k,free in enumerate(spaces):
            for x,y,r,s in free:
                for a,b,turn in ((w,h,False),(h,w,True)):
                    if x+a<=r and y+b<=s:options.append((min(r-x-a,s-y-b),max(r-x-a,s-y-b),k,x,y,a,b,turn))
        if not options:
            spaces.append([(0,0,PIXELS,PIXELS)])
            options=[(0,0,len(spaces)-1,0,0,w,h,False)]
        _,_,k,x,y,a,b,turn=min(options)
        placements[i]=(k,x+4,y+4,turn)
        free=set()
        for l,t,r,s in spaces[k]:
            if x>=r or y>=s or x+a<=l or y+b<=t:free.add((l,t,r,s));continue
            if l<x:free.add((l,t,x,s))
            if r>x+a:free.add((x+a,t,r,s))
            if t<y:free.add((l,t,r,y))
            if s>y+b:free.add((l,y+b,r,s))
        spaces[k]=[p for p in free if not any(q!=p and q[0]<=p[0] and q[1]<=p[1] and q[2]>=p[2] and q[3]>=p[3] for q in free)]
    return len(spaces),placements
def detail_paint(image,product,density):
    """Object-specific engraved panel layout on the actual planar charts.

    Preserve the shared physical finish; only broad fabricated casing parts
    have additional service seams, guarded vent cuts and bolted edge panels.
    Pixels are clipped to their actual exported UV triangles, not a generic
    wall-like rectangle projected indiscriminately over shapes.
    """
    group=defaultdict(list)
    roles={'chassis_cast','battery_housing','mast_column','upper_drive','screen_housing','tapered_spine','skid_base','cast_foot','elbow_joint','bottom_rail','desk_front_frame','side_stamping','access_door','keybed_cast','scanner_readout_body','wash_cabinet_door','oven_door_frame','oven_door','chiller_door','chiller_frame','table_spine','pedestal_end_cap','bench_pressed_shell','sorter_welded_body','sorter_service_door','bed_lift_shell','bed_service_cover','bedside_casing','prep_cabinet_shell','prep_door','analyzer_main_body','analyzer_screen_bezel','furnace_cast','furnace_service_cover','lower_thermal_plate','flange_hex_fastener','furnace_inspection_column','furnace_vent_module'}
    for _,c,t,_ in product:
        role=c['name'].split('_',1)[1]
        if role not in roles:continue
        n=unit(geometric(t))
        if abs(n[1])>.88:continue
        plane=tuple(round(q,4)for q in (*n,dot(n,t[0][0])))
        group[(id(c),role,plane)].append(t)
    rng=random.Random(741)
    for (_,role,_),ts in group.items():
        area=sum(sqrt(dot(geometric(t),geometric(t)))*.5 for t in ts)
        if area<.035:continue
        points=[uv for t in ts for _,_,uv in t];a,b=map(min,zip(*points));c,d=map(max,zip(*points));w,h=c-a,d-b
        if min(w,h)<14:continue
        # A two-sided painted seal and small service stencil, subordinate to
        # the already geometric enclosure. The metric gap is independent
        # of texture density: 12 mm from the actual physical seam.
        pad=max(3,int(density*.019));box=(round(a+pad),round(b+pad),round(c-pad),round(d-pad))
        if box[2]-box[0]<10 or box[3]-box[1]<10:continue
        mask=Image.new('L',image.size,0);draw=ImageDraw.Draw(mask)
        for t in ts:draw.polygon([uv for _,_,uv in t],fill=255)
        # Erode the chart mask: painted seal cannot spill on a bevel or
        # adjacent disconnected atlas chart.
        mask=mask.filter(ImageFilter.MinFilter(5))
        x0,y0,x1,y1=box
        overlay=image.copy();pen=ImageDraw.Draw(overlay)
        base=image.getpixel((round((a+c)*.5),round((b+d)*.5)))
        shade=tuple(max(0,int(v*.46))for v in base)
        light=tuple(min(255,int(v*1.27+12))for v in base)
        if role in ('mast_column','bottom_rail') and max(w,h)>min(w,h)*3:
            # Tall mast faces: sectional maintenance plates following the
            # long axis, no repeated giant hazard paint on the whole mast.
            count=max(1,int(max(w,h)/(density*.67)))
            for k in range(count):
                if w>h:
                    l=round(x0+(x1-x0)*k/count)+1;r=round(x0+(x1-x0)*(k+1)/count)-1;t=y0;z=y1
                else:
                    l=x0;r=x1;t=round(y0+(y1-y0)*k/count)+1;z=round(y0+(y1-y0)*(k+1)/count)-1
                if r-l>6 and z-t>6:
                    pen.rectangle((l,t,r,z),outline=shade,width=1)
                    pen.line((l+2,t+2,r-2,t+2),fill=light,width=1)
        else:
            pen.rounded_rectangle(box,radius=min(3,pad),outline=shade,width=2)
            pen.line((x0+2,y0+2,x1-2,y0+2),fill=light,width=1)
            if role in ('battery_housing','screen_housing','upper_drive','tapered_spine','furnace_vent_module') and min(w,h)>35:
                # Bespoke guarded vents on a real removable service plate,
                # occupying the lower third rather than the whole face.
                l=x0+max(3,(x1-x0)//7);r=x1-max(3,(x1-x0)//7);top=y0+(y1-y0)//2;bottom=y1-5
                if bottom-top>8 and r-l>10:
                    pen.rounded_rectangle((l,top,r,bottom),radius=2,fill=shade,outline=light,width=1)
                    for yy in range(top+3,bottom-1,4):pen.line((l+2,yy,r-2,yy),fill=light,width=1)
            # Tiny fastener wells and short print, not oversized symbol.
            for x,y in ((x0+3,y0+3),(x1-3,y0+3),(x0+3,y1-3),(x1-3,y1-3)):
                pen.ellipse((x-2,y-2,x+2,y+2),fill=shade,outline=light,width=1)
                pen.line((x-1,y,x+1,y),fill=shade)
        # Gentle isolated scuffs at fasteners and impact edges, fixed seed.
        for j in range(max(4,int(area*65))):
            x=rng.randint(x0,x1);y=rng.choice((rng.randint(y0,min(y1,y0+4)),rng.randint(max(y0,y1-4),y1)))
            pen.line((x,y,min(x1,x+rng.randint(1,3)),y),fill=light,width=1)
        image.paste(overlay,(0,0),mask)
    return image


def cook_shared_export(path):
    """Canonical distant hard-surface props using existing shared paint tiles.

    Actual connected Scener metric charts and normals survive; no per-model
    unique raster atlas, no new texture allocation or shadow card.
    """
    mesh,charts,raw,removed=read_export(path,full_lens=True)
    for chart in charts:
        role=chart['role']
        if role not in TILES and role not in SHARED_STATION_SURFACES:
            raise ValueError(f"{path.stem}: non-shared chart role {role}")
        repeat=SHARED_STATION_SURFACES.get(role,('',TILE_METRES))[1]
        for tri in chart['faces']:
            mesh.groups[role].append(tuple((p,n,(uv[0]/repeat,uv[1]/repeat))for p,n,uv in tri))
    if not mesh.groups or any(r not in TILES and r not in SHARED_STATION_SURFACES for r in mesh.groups):
        raise ValueError(f"{path.stem}: existing shared texture role required")
    print(f"{mesh.name}: canonical Scener raw {raw}, degenerate {removed}, {len(mesh.triangles())} actual tris, {len(charts)} charts, shared paint tiles only")
    return mesh


def cook_export(path,textures,baker):
    mesh,charts,raw,removed=read_export(path)
    # Large overhead machinery can use two atlases, retaining useful detail
    # at sane object scale. Small hero props target close-up 160–240px/m.
    for density in (240,210,180,160,140,120,100,80,70,60,55,50,45,38) if mesh.name=="FurnaceCrucible" else (240,210,180,160,140,120,100,80,70,60):
        packed=layout(charts,density)
        if packed and packed[0]<=3:break
    else:raise ValueError(f'{path.stem}: chart budget')
    count,placements=packed
    faces=[];edges=defaultdict(list)
    for i,c in enumerate(charts):
        k,x,y,turn=placements[i]
        for tri in c['faces']:
            nt=unit(geometric(tri));wear=[0.,0.,0.]
            vv=[]
            for p,n,(u,v) in tri:
                a,b=(v*density,u*density) if turn else (u*density,v*density)
                vv.append((p,n,(x+a,y+b)))
            # The edge-wear mask uses actual shared physical edges, not UV
            # chart cuts or planar triangle diagonals, as in Harbor.
            for j in range(3):
                edge=tuple(sorted(tuple(round(q,5)for q in tri[z][0])for z in ((j+1)%3,(j+2)%3)))
                edges[edge].append((nt,tri[j][0],wear,j))
            faces.append((k,c,tuple(vv),wear))
    for edge,link in edges.items():
        if len(link)!=2:continue
        (a,_,wa,i),(b,opposite,wb,j)=link
        angle=1-dot(a,b)
        if angle>.22 and dot(a,sub(opposite,edge[0])) < -1e-5:
            wa[i]=wb[j]=min(1.,angle*1.6)
    for sheet in range(count):
        product=[row for row in faces if row[0]==sheet]
        payload=bytearray(struct.pack('<III',PIXELS,len(product),0))
        mat=f'PropHero{mesh.name}{sheet}'
        for _,c,tri,wear in product:
            for p,n,(x,y) in tri:
                # Shared finish raster: linear authored RGB, material 2=metal
                # or 3=soft surface, physical triangle corner, actual pixel UV.
                payload.extend(struct.pack('<14f',*p,*n,0.,0.,*c['rgb'],3. if c['role']=='PropRubber' else 2.,x,y))
            payload.extend(struct.pack('<3f',*wear))
            mesh.groups[mat].append(tuple((p,n,(x/PIXELS,1-y/PIXELS))for p,n,(x,y) in tri))
        data=subprocess.check_output([str(baker)],input=payload)
        assert len(data)==PIXELS*PIXELS*3
        detail_paint(Image.frombytes('RGB',(PIXELS,PIXELS),data),product,density).save(textures/(mat.lower()+'.jpg'),quality=94,optimize=True,subsampling=0)
    print(f'{mesh.name}: Scener raw {raw}, degenerate pole/zero-area {removed}, actual {len(mesh.triangles())} triangles, {len(charts)} charts, {count} atlas x512, {density}px/m')
    return mesh
