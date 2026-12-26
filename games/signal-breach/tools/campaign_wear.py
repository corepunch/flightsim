"""Bake chipped enamel on physical edges of the shared campaign equipment."""
from collections import defaultdict
from math import ceil, cos, dist, exp, hypot, tau
from random import Random

from PIL import Image, ImageChops, ImageDraw

from cold_return_props import LENSES, PAINT, PANELS, model, paint_atlas
from enemy_mesh import cross, dot, sub, unit
from prop_campaign import curves

SIZE = 2048
PAD = 3
CLEAN = LENSES | {"glass", "rubber", "black"}


def convex_edges(faces):
    """Match Harbor's prop_bake rule across discontinuous paint, normals and UVs."""
    links = defaultdict(list)
    weights = []
    for index, (_, points, _) in enumerate(faces):
        normal = unit(cross(sub(points[1], points[0]), sub(points[2], points[0])))
        weights.append([0.]*len(points))
        for i, a in enumerate(points):
            b = points[(i+1) % len(points)]
            edge = tuple(sorted(tuple(round(x, 5) for x in p) for p in (a,b)))
            links[edge].append((index, i, normal, points[i-1]))
    for edge, sides in links.items():
        if len(sides) != 2:
            continue
        (i, a, n, _), (j, b, m, opposite) = sides
        angle = 1-dot(n,m)
        if angle > .22 and dot(n, sub(opposite, edge[0])) < -1e-5:
            weights[i][a] = weights[j][b] = min(1., angle*1.6)
    return weights


def wear_mask(size, uv, weights, seed, density):
    """Break the rim into runs, pits and short scrapes within a 19 mm band."""
    rng = Random(seed)
    w, h = size
    mask = Image.new("L", size)
    draw = ImageDraw.Draw(mask)
    rim = max(1.25, .019*density)
    pixels = [(u*(w-1), v*(h-1)) for u,v in uv]
    for i, amount in enumerate(weights):
        if not amount:
            continue
        (x,y), (u,v) = pixels[i], pixels[(i+1)%len(pixels)]
        length = max(1, ceil(hypot(u-x,v-y)))
        dx,dy = (u-x)/length,(v-y)/length
        # The undercoat is visible in the gaps between bright chips.
        draw.line((x,y,u,v), round(36*amount), max(1,round(rim*.83)))
        start = 0
        while start < length:
            end = min(length, start+rng.randint(1, max(3,round(4*rim))))
            depth = rng.uniform(.14,1.15)*rim
            value = rng.uniform(.1,1.)
            if value>.43:
                for k in range(start,end):
                    p,q = x+dx*k,y+dy*k
                    radius = max(.26,depth*rng.uniform(.52,1.16))
                    tone = round(255*min(1.,amount*(value+rng.uniform(-.12,.21))))
                    draw.line((p+dy*radius,q-dx*radius,p-dy*radius,q+dx*radius),tone)
                    if rng.random()<.14:
                        t = rng.choice((-1,1))*rng.uniform(1,2.4)*rim
                        draw.point((p+dy*t,q-dx*t),tone)
            start=end
    # A one-texel chip can swallow the entire painted face of a thin cable.
    strength = max(.12, min(1., (min(w,h)-2)/12))
    return mask if strength == 1 else mask.point(lambda p: round(p*strength))


def canopy(w, h):
    """Bake the reflection of a skylight continuously around the glazing."""
    tile = Image.new("RGB", (w,h))
    for x in range(w):
        angle = tau*x/(w-1)
        arc = cos(angle+.7)
        window = (.6+.4*cos(angle-.4))**3
        for y in range(h):
            t = y/(h-1)
            sky = exp(-((t-.35-.09*arc)/.17)**2)*window
            strip = exp(-((t-.52-.12*arc)/.025)**2)*max(0,arc)
            light = .65*sky+.85*strip
            tile.putpixel((x,y), (round(13+115*light), round(41+27*(1-t)+145*light),
                                  round(54+33*(1-t)+148*light)))
    return tile


def dimensions(points, uv):
    # Recover the two metric spans from the original fitted face UVs.
    spans = []
    for axis in (0,1):
        distances = []
        for i,p in enumerate(points):
            du = abs(uv[i][axis]-uv[i-1][axis])
            dv = abs(uv[i][1-axis]-uv[i-1][1-axis])
            if du > .05 and du >= dv:
                distances.append((dv/du,dist(p,points[i-1])/du))
        spans.append(min(distances)[1] if distances else max(dist(p,points[0]) for p in points))
    return spans


def islands(names, sheet):
    for name in sorted(names):
        bounds, faces = model(name)
        for i, ((mat, points, uv), edges) in enumerate(zip(faces, convex_edges(faces))):
            if mat in CLEAN or not any(edges) or all(y<=bounds[1][0]+1e-5 for x,y,z in points):
                continue
            u,v = zip(*uv)
            rect = tuple(round(t*sheet.width) for t in (min(u),min(v),max(u),max(v)))
            st = [((x-min(u))/(max(u)-min(u)), (y-min(v))/(max(v)-min(v))) for x,y in uv]
            width,height = dimensions(points,st)
            if min(width,height)<.032:
                continue
            yield (name,i),mat,st,rect,edges,width,height
        for i,(mat,rows) in enumerate(curves(name)):
            wrapped = rows[0][0]==rows[0][-1]
            # Only the two exposed lips wear on a closed lathe. The joined
            # quadratic spans and the longitude seam have no physical ridge.
            edges = (1,0,1,0) if wrapped else (1,1,1,1)
            if mat in CLEAN:
                edges = (0,0,0,0)
            def span(row):
                return sum(dist(a,b) for a,b in zip(row,row[1:]))
            width = max(map(span,rows))
            height = max(map(span,zip(*rows)))
            yield (name,~i),mat,[(0,0),(1,0),(1,1),(0,1)],None,edges,width,height


def pack(charts, density, reserved):
    # Shelf pack with a reserved square for unmodified small parts and lenses.
    order = sorted(charts, key=lambda a: (-a[-1], -a[-2], a[0]))
    x,y,bottom = reserved,0,0
    packed = {}
    for key,mat,st,rect,edges,width,height in order:
        w,h = max(4,ceil(density*width)),max(4,ceil(density*height))
        if x+w+2*PAD>SIZE:
            y=bottom
            x=reserved if y<reserved else 0
        if x+w+2*PAD>SIZE or y+h+2*PAD>SIZE:
            return None
        packed[key]=(x+PAD,y+PAD,w,h)
        x+=w+2*PAD
        bottom=max(bottom,y+h+2*PAD)
    return packed


def bleed(atlas, tile, x, y):
    w,h=tile.size
    atlas.paste(tile,(x,y))
    for src,dst in ((0,x-PAD),(w-1,x+w)):
        atlas.paste(tile.crop((src,0,src+1,h)).resize((PAD,h)),(dst,y))
    for src,dst in ((y,y-PAD),(y+h-1,y+h)):
        row=atlas.crop((x-PAD,src,x+w+PAD,src+1))
        atlas.paste(row.resize((w+2*PAD,PAD)),(x-PAD,dst))


class EquipmentAtlas:
    def __init__(self, names, path):
        sheet=paint_atlas()
        # Congruent facets on repeated fittings can share a tile. Compare the
        # whole perimeter (including edge exposure), not just its bounding box.
        charts=[]
        aliases={}
        unique={}
        for chart in islands(names,sheet):
            key,mat,st,rect,edges,width,height=chart
            signature=(mat,round(width,3),round(height,3),tuple(round(e,3) for e in edges),
                       tuple((round(u,4),round(v,4)) for u,v in st))
            if signature in unique:
                aliases[key]=unique[signature]
            else:
                unique[signature]=key
                charts.append(chart)
        for density in range(120,39,-4):
            self.packed=pack(charts,density,sheet.width)
            if self.packed:
                break
        else:
            raise ValueError("Equipment exceeds the shared atlas")
        self.scale=sheet.width/SIZE
        self.density=density
        image=Image.new("RGB",(SIZE,SIZE))
        image.paste(sheet)
        self.faces={}
        for key,mat,st,rect,edges,width,height in charts:
            x,y,w,h=self.packed[key]
            if mat in PANELS or mat in ("stripe","vent"):
                tile=sheet.crop(rect)
            elif mat=="glass":
                tile=canopy(w,h)
            else:
                tile=sheet.crop((13,13,115,115))
            tile=tile.resize((w,h),Image.Resampling.BICUBIC)
            if mat not in PANELS and mat!="glass":
                rgb=PAINT[mat]
                color=tuple((rgb>>s)&255 for s in (16,8,0))
                tile=ImageChops.multiply(tile,Image.new("RGB",tile.size,color))
            if any(edges):
                mask=wear_mask((w,h),st,edges,f"{key[0]}/{key[1]}",density)
                # A warm primer line separates chipped paint from raw metal.
                primer=mask.point(lambda q:min(115,q*1.35))
                tile.paste((72,46,32),mask=primer)
                tile.paste((229,223,204),mask=mask)
            bleed(image,tile,x,y)
            self.faces[key]=[self.uv(key,u,v) for u,v in st]
        for key,original in aliases.items():
            self.packed[key]=self.packed[original]
            self.faces[key]=self.faces[original]
        image.save(path)

    def uv(self,key,u,v):
        x,y,w,h=self.packed[key]
        return ((x+.5+u*(w-1))/SIZE,(y+.5+v*(h-1))/SIZE)

    def face(self,name,index,uv):
        if (name,index) in self.faces:
            return self.faces[name,index],True
        return [(u*self.scale,v*self.scale) for u,v in uv],False
