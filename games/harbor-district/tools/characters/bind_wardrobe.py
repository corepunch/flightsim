"""Bake each native wardrobe mesh and its selected materials to one atlas."""

import argparse

import numpy as np
from PIL import Image

from cast_design import CAST, PROFILES, WOMEN, FEMALE_LOOKS, FACE_ART, TOP_ART, feminine, face_uv, body_uv, top_uv, hair_geometry


def add_mesh_options(parser):
    parser.add_argument('--joined-shoes',action=argparse.BooleanOptionalAction,default=True,
                        help='Join long trouser cuffs to open shoes.')
    parser.add_argument('--merged-hands',action=argparse.BooleanOptionalAction,default=True,
                        help='Use a rigid finger pad and thumb per hand.')


def atlas(parts, maps, upper, lower, tone, size, work, woman=None):
    """Bake only the selected cells. Extrude edges before JPEG compression."""
    from complexion import tinted
    from garment_tops import fabric_names
    boxes = {upper:(0,0,512,168), lower:(0,168,512,336),
             'head':(0,336,216,512), 'body':(216,336,368,512),
             'uppers':(368,336,512,480)}
    scale = size // 512
    image = Image.new('RGB',(size,size))
    charts = {}
    for part, box in boxes.items():
        path, chart = maps[part]
        x,y,r,b = (v*scale for v in box)
        pad = 4*scale
        lo,hi = (np.vstack(chart).min(0),np.vstack(chart).max(0))
        with Image.open(path) as source:
            bounds = np.r_[lo,hi]*np.tile(source.size,2)
            cell = source.crop(tuple(bounds.round().astype(int))).convert('RGB')
        if woman is not None and part=='body':
            # Match existing original skin sheet to the new facial albedo.
            # Match broad edge skin, not lips, hair or a highlight.
            with Image.open(FACE_ART) as source:
                row,col = divmod(woman.cell,2)
                fw,fh = source.width/2,source.height/2
                a = np.asarray(source.crop((int((col+.08)*fw),int((row+.82)*fh),
                                             int((col+.15)*fw),int((row+.91)*fh))),float)
                target = np.median(a.reshape(-1,3),axis=0)
            # Existing skin sheet has large arm swatches in upper area.
            im = np.asarray(cell,float)
            sample=im[int(.10*cell.height):int(.25*cell.height),int(.15*cell.width):int(.35*cell.width)]
            base = np.median(sample.reshape(-1,3),axis=0)
            delta=np.clip(target/np.maximum(base,1),.70,1.55)
            cell=Image.fromarray(np.uint8(np.clip(im*delta,0,255)))
        elif woman is None and part in ('head','body') and tone:
            crop = work/f'{part}.png'
            cell.save(crop)
            with Image.open(tinted(crop,tone,work)) as painted:
                cell = painted.convert('RGB')
        dims = (r-x-2*pad,b-y-2*pad)
        cell = cell.resize(dims,Image.Resampling.LANCZOS)
        image.paste(Image.fromarray(np.pad(np.asarray(cell),((pad,pad),(pad,pad),(0,0)),mode='edge')), (x,y))
        # Separate collars and hoods use the same crop and UV transform as the shirt.
        for name in (fabric_names(upper) if part==upper else (part,)):
            source,uvs = maps[name]
            assert source == path
            charts[name] = [((np.asarray(face)-lo)/(hi-lo)*dims+[x+pad,y+pad])/size for face in uvs]
    # The rubber sole and midsole use face colors in the source wardrobe.
    swatches = {}
    charts['shoes'] = []
    for face, color in parts['shoes']:
        i = swatches.setdefault(color,len(swatches))
        x = (368+48*i)*scale
        image.paste(color,(x,480*scale,x+48*scale,size))
        charts['shoes'].append([((x+24*scale)/size,496/512)]*len(face))
    assert len(swatches) <= 3 and parts.keys() == charts.keys()
    image.save(work/'Body.jpg',quality=96,subsampling=0)
    return charts


def skin_weights(ids, weights):
    """Keep the strongest three influences and zero-fill the USD fourth slot."""
    if not all(weights):
        return ids, weights
    strongest = sorted(range(4), key=weights.__getitem__, reverse=True)[:3]
    total = sum(weights[i] for i in strongest)
    return [ids[i] for i in strongest]+[0], [weights[i]/total for i in strongest]+[0.]


def sleeve_section(points, triangles, dominant, side, shoulder, elbow):
    """Measure the cross section halfway along the upper-arm bone in metres."""
    axis = elbow-shoulder
    axis /= np.linalg.norm(axis)
    out = np.array([-axis[1],axis[0],0.])
    if side=='R_':
        out = -out
    arm = np.isin(dominant,[side+'UpperArm',side+'ForeArm'])
    faces = triangles[arm[triangles].all(1)]
    a,b = faces.ravel(),np.roll(faces,1,1).ravel()
    depth = (points-(shoulder+elbow)/2) @ axis
    across = (points-shoulder) @ out
    cut = (depth[a]<=0)&(depth[b]>0)
    a,b = a[cut],b[cut]
    t = depth[a]/(depth[a]-depth[b])
    section = across[a]+t*(across[b]-across[a])
    return section.min(),section.max()


def fit_sleeves(points, triangles, bones, weights, joints):
    """Keep the arm inside a slim sleeve when a torso profile narrows."""
    bones, weights = np.asarray(bones), np.asarray(weights)
    dominant = bones[np.arange(len(points)),weights.argmax(1)]
    for side,sign in [('L_',1),('R_',-1)]:
        shoulder,elbow,wrist = [joints[side+part] for part in ('UpperArm','ForeArm','Hand')]
        inner,outer = sleeve_section(points,triangles,dominant,side,shoulder,elbow)
        # Recenter a sleeve if its outer quarter contains the arm axis or
        # the axis lies outside. Leave roomier coats and their drape intact.
        if outer >= (outer-inner)/4:
            continue
        inset = -(inner+outer)/2
        radius = (outer-inner)/2
        arm = np.isin(bones,[side+'UpperArm',side+'ForeArm'])
        influence = (arm*weights).sum(1)
        # Carry the cap up to the shoulder and blend into the collar.
        # Taper to zero before the wrist to retain the original grip.
        x,y,_ = points.T
        def ease(t):
            t = np.clip(t,0.,1.)
            return t*t*(3-2*t)
        cap = ease(1-abs(y-shoulder[1])/(2*radius))*ease(1+(sign*x-abs(shoulder[0]))/(2*radius))
        blend = np.maximum(influence,cap)*ease((y-wrist[1])/(elbow[1]-wrist[1]))
        points[:,0] += sign*inset*blend
        points[:,1] += min(inset/2,radius/3)*cap


def trim_shoulders(mesh):
    """Remove skin under opaque sleeve caps, retaining the exposed neckline."""
    points,normals,tri,uv,bones,weights=mesh
    # The upper torso is a separate skin panel in the atlas. Its outer
    # faces can cut through a shirt as the clavicle and arm counter-rotate.
    u,v=(np.asarray(uv)*[512,-512]+[0,512]).T
    body=(u>=216)&(u<368)&(v>336)&(points[:,1]>1.38)
    cap=body[tri].all(1)&(abs(points[tri,0]).max(1)>.14)
    keep,indices=np.unique(tri[~cap].ravel(),return_inverse=True)
    return (points[keep],normals[keep],indices.reshape(-1,3),np.asarray(uv)[keep],
            [bones[i] for i in keep],[weights[i] for i in keep])


def make(model, number, rig, size, work, *, appearance=None, joined_shoes=True, merged_hands=True):
    from character_lineup import CAST as lineup, TONES
    from garment_glb import indexed
    from garment_rig import vertex_weights
    from garments import LOOKS
    from wardrobe_texture import painted
    upper,shirt,pants,seed,crown,*_ = lineup[number-1]
    woman=WOMEN.get(appearance)
    if woman:
        upper,shirt,pants,seed,crown=FEMALE_LOOKS[appearance]
    physique,trap=PROFILES.get(appearance,('standard',0))
    lower = LOOKS[upper]
    rest = {}
    parts,maps = painted(model,upper,lower,(1 if woman else number,shirt,pants),head_seed=seed,
                         crown=crown,physique=physique,trapezius=trap,rest_parts=rest,
                         joined_shoes=joined_shoes,merged_hands=merged_hands)
    hair_start=len(parts['head'])
    if woman:
        hair,hair_uv=hair_geometry(appearance,woman)
        maps['head'] = FACE_ART,face_uv(maps['head'][1],woman)+hair_uv
        parts['head'].extend(hair)
        rest['head'].extend(hair)
        maps['body'] = maps['body'][0],body_uv(maps['body'][1],woman)
        from garment_tops import fabric_names
        for name in fabric_names(upper):
            maps[name]=TOP_ART,top_uv(maps[name][1],woman)
    charts = atlas(parts,maps,upper,lower,TONES[number-1],size,work,woman)
    names = rig.names
    points,triangles,uvs,bones,blends,normal_groups = [],[],[],[],[],[]
    for name,faces in parts.items():
        vertices,polygons,_,_ = indexed(faces)
        corners = {}
        for f,(polygon,chart,(original,_)) in enumerate(zip(polygons,charts[name],rest[name],strict=True)):
            if f in getattr(faces,'covered',()):
                continue
            indices = []
            for v,uv,point in zip(polygon,chart,original,strict=True):
                key = (v,*uv)
                if key not in corners:
                    corners[key] = len(points)
                    is_hair = name=='head' and f>=hair_start
                    points.append(feminine(vertices[v],woman) if woman and not is_hair else vertices[v])
                    normal_groups.append((name,v))
                    uvs.append((uv[0],1-uv[1]))
                    ids,w = ((names.index('Head'),0,0,0),(1.,0.,0.,0.)) if is_hair else vertex_weights(faces,point,name)
                    ids,w = skin_weights(ids,w)
                    bones.append([names[j] if amount else None for j,amount in zip(ids,w)])
                    blends.append(w)
                indices.append(corners[key])
            triangles.append(indices[:3])
            if len(indices)==4:
                triangles.append([indices[0],indices[2],indices[3]])
    points = np.asarray(points)[:,[0,2,1]] * [.01,.01,-.01]
    # Smooth the original cage across UV seams.
    groups = {}
    group = np.array([groups.setdefault(key,len(groups)) for key in normal_groups])
    tri = np.asarray(triangles)
    fit_sleeves(points,tri,bones,blends,rig.points)
    a,b,c = points[tri].transpose(1,0,2)
    normals = np.zeros((len(groups),3))
    np.add.at(normals,group[tri],np.cross(b-a,c-a)[:,None,:])
    normals /= np.linalg.norm(normals,axis=1,keepdims=True)
    return trim_shoulders((points,normals[group],tri,uvs,bones,blends))
