"""Measure built architectural profiles in the actual IBSP46 render triangles."""
import math
import struct
from pathlib import Path


def _reveal_area(points, bounds):
    """Exact (up to float roundoff) triangle area inside a door reveal's Y/Z rectangle."""
    p=[(v[1],v[2]) for v in points]
    for axis,edge,sign in ((0,bounds[0],1),(0,bounds[1],-1),(1,bounds[2],1),(1,bounds[3],-1)):
        if not p:return 0.
        out=[];a=p[-1]
        for b in p:
            a_in=sign*(a[axis]-edge)>=0; b_in=sign*(b[axis]-edge)>=0
            if a_in != b_in:
                t=(edge-a[axis])/(b[axis]-a[axis])
                out.append((a[0]+t*(b[0]-a[0]),a[1]+t*(b[1]-a[1])))
            if b_in:out.append(b)
            a=b
        p=out
    return .5*abs(sum(a[0]*b[1]-a[1]*b[0] for a,b in zip(p,p[1:]+p[:1])))


def _check_gallery_reveals(triangles):
    # Compile-time guard against identical-depth faces: the same solid union
    # must have precisely one opaque finish on each side of the 2.2 m openings.
    # Insets avoid measuring a different adjoining wall or the edge itself.
    for x in (-6.5,-4.3,4.3,6.5):
        sides=[(role,p) for role,*p in triangles if all(abs(v[0]-x)<.02 for v in p)]
        for lo,hi,finish in ((.01,.19,'black-marble'),(.23,2.77,'ivory')):
            bounds=(14.44,14.68,lo,hi);expect=(bounds[1]-bounds[0])*(hi-lo)
            areas={}
            for role,p in sides:areas[role]=areas.get(role,0.)+_reveal_area(p,bounds)
            if abs(areas.get(finish,0.)-expect)>1e-5 or sum(v for key,v in areas.items() if key!=finish)>1e-5:
                raise ValueError(f'Gallery jamb x={x} z={lo}:{hi} has overlapping/missing finishes: {areas}')
    return 4


def _check_counter_plinths(triangles):
    # The cream counter's four marble toes are not veneers on a walnut box.
    # An uncut walnut front behind the marble end creates a second occluder
    # at near-identical depth on a real reception-camera ray.
    for y in (7.35,8.32,9.29,10.26):
        box=(y+.025,y+.70,.012,.118);expected=(box[1]-box[0])*(box[3]-box[2])
        for x,finish,visible in ((3.52,'black-marble',True),(3.65,'dark-walnut',False)):
            area=sum(_reveal_area(pts,box) for role,*pts in triangles
                     if role==finish and all(abs(p[0]-x)<.008 for p in pts))
            if abs(area-(expected if visible else 0.))>1.e-5:
                raise ValueError(f'Counter bay at {y}: {finish} surface area {area}, exposed={visible}')
    return 4


def measure(data):
    if data[:8] != b'IBSP'+struct.pack('<i',46):
        raise ValueError('Grand Meridian requires a Quake III BSP')
    def lump(number):
        start,length=struct.unpack_from('<ii',data,8+number*8)
        return memoryview(data)[start:start+length]
    roles=[r[0].split(b'\0')[0].decode('ascii') for r in struct.iter_unpack('<64sii',lump(1))]
    vertices=[tuple(c/32 for c in r[:3]) for r in struct.iter_unpack('<10f4B',lump(10))]
    indices=[r[0] for r in struct.iter_unpack('<i',lump(11))]
    triangles=[]
    for f in struct.iter_unpack('<26i',lump(13)):
        # Planar render faces only. No invisible brushes/clip hulls or guesses
        # from metadata. Landmark features must genuinely be lightmapped.
        if f[2]!=1 or f[7]<0:continue
        vs=indices[f[5]:f[5]+f[6]]
        for k in range(0,len(vs),3):
            triangles.append((roles[f[0]].removeprefix('textures/meridian/'),
                              *(vertices[f[3]+j] for j in vs[k:k+3])))
    def cast(origin,axis):
        # Positive axis ray, tested by barycentric projection onto its transverse plane.
        i,j=(axis+1)%3,(axis+2)%3;best=None
        for role,a,b,c in triangles:
            if origin[i]<min(a[i],b[i],c[i])-1e-6 or origin[i]>max(a[i],b[i],c[i])+1e-6 or origin[j]<min(a[j],b[j],c[j])-1e-6 or origin[j]>max(a[j],b[j],c[j])+1e-6:continue
            u,v=b[i]-a[i],b[j]-a[j];s,t=c[i]-a[i],c[j]-a[j];det=u*t-v*s
            if abs(det)<1e-8:continue
            p,q=origin[i]-a[i],origin[j]-a[j]
            h=(p*t-q*s)/det;k=(u*q-v*p)/det
            if h<-.00001 or k<-.00001 or h+k>1.00001:continue
            z=a[axis]+h*(b[axis]-a[axis])+k*(c[axis]-a[axis])
            if z>=origin[axis] and (best is None or z<best[0]):best=(z,role)
        if best is None:raise ValueError(f'No architectural surface on ray {origin}')
        return best
    def close(measured,expected,role):
        if abs(measured[0]-expected)>.016 or measured[1]!=role:
            raise ValueError(f'Missing fitted {role}: received {measured}, expected {expected:.3f}')
    spans=[]
    for x in (-7.15,7.15):
        for lo,hi in ((5.4,10.05),(10.05,13.4)):
            def roof(f):
                return cast((x,lo+f*(hi-lo),3.7),2)
            a,b,c=roof(.16),roof(.505),roof(.84)
            half=(hi-lo)/2; rise=5.52-4.38
            radius=(half*half+rise*rise)/(2*rise)
            # The central stone has a flat chord, not the circular limit.
            expected=5.52-radius+radius*math.cos(math.asin(half/radius)/7)-.13
            close(b,expected,'ivory')
            if a[1]!='pale-stone' or c[1]!='pale-stone' or b[0]-max(a[0],c[0])<.17 or abs(a[0]-c[0])>.018:
                raise ValueError(f'Arch intrados has no symmetric rise: {a,b,c}')
            spans.append([round(z[0],4) for z in (a,b,c)])
    wells=[]
    for y in (7.2,11.8):
        rows=[cast((x,y,4.0),2) for x in (2.99,2.79,2.69,1.52)]
        for got,want,role in zip(rows,(5.63,5.78,5.89,6.10),('pale-stone','ivory','brass','ivory')):
            close(got,want,role)
        wells.append([round(a[0],3) for a in rows])
    recess=cast((8.4,7.58,1.41),0);stile=cast((8.4,7.15+.12+(3.70-.24)/6,1.41),0)
    close(recess,9.30,'book');close(stile,9.07,'dark-walnut')
    # The original wall rail at y=8 used to stripe through all three cubbies.
    # Prove each opening sees only the fitted facing rather than the wall bead.
    for z in (1.42,1.94,2.51):close(cast((8.4,8.0,z),0),9.30,'book')
    under=cast((-1.6,22.30,.90),0);jamb=cast((-1.6,21.29,.90),0)
    close(under,-.77,'black-marble');close(jamb,-.98,'pale-stone')
    return {'certifiedSingleOwnerCounterPlinths':_check_counter_plinths(triangles),
            'certifiedSingleFinishGalleryReveals':_check_gallery_reveals(triangles),
            'compiledArchIntradosMetres':spans,'compiledCofferZMetres':wells,
            'compiledKeyPressDepthMetres':round(recess[0]-stile[0],3),
            'compiledHearthDepthMetres':round(under[0]-jamb[0],3)}


if __name__=='__main__':
    import sys,json
    print(json.dumps(measure(Path(sys.argv[1]).read_bytes()),indent=2))
