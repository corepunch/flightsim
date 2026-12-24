"""Static sky visibility baked from the surrounding roofline, in linear vertex color."""
import math
import numpy as np
from PIL import Image, ImageDraw


# Ground AO integrates the part of a cosine-weighted hemisphere which is
# visible within 14 m. Project each finite sky ray through the actual footprint
# prisms. A shared mask unions occluders, so a party wall is never counted twice.
def ground_visibility(low, buildings, reach=14.):
    from shapely.geometry.polygon import orient

    # Four subpixels straddle each integer-metre node (including both map edges).
    # All tiles are cut from this one lattice, never baked in isolation.
    shape = tuple(2*(-2*np.asarray(low, dtype=int)+1))
    volumes = []
    solid = Image.new('L', shape)
    def face(image, rings, offset):
        coords = [np.rint(r+offset).astype('i4') for r in rings]
        if len(coords)==1:
            ImageDraw.Draw(image).polygon(coords[0].ravel().tolist(), fill=1)
        else:
            # Punch holes only in this volume, not in adjacent/overlapping solids.
            lo,hi = coords[0].min(axis=0),coords[0].max(axis=0)
            mask = Image.new('L', tuple(hi-lo+1))
            pen = ImageDraw.Draw(mask)
            for i,r in enumerate(coords):
                pen.polygon((r-lo).ravel().tolist(), fill=int(i==0))
            image.paste(1, tuple(lo), mask.point(lambda v: v*255))

    for polygon,top,base in buildings:
        if top<=base or base>=reach:
            continue
        p = orient(polygon)
        rings = [2*(np.asarray(r.coords)[:,:2]-low)+.5 for r in (p.exterior,*p.interiors)]
        a = np.concatenate([r[:-1] for r in rings])
        b = np.concatenate([r[1:] for r in rings])
        volumes.append((rings,a,b,b-a,float(top),max(0.,float(base))))
        if base<=0:
            face(solid,rings,0)

    # Uniform increments in sin(elevation)^2 give equal diffuse irradiance.
    # Rotate alternate elevation rings to avoid aligning the samples with roads.
    around,levels = 16,4
    hits = np.zeros(shape[::-1],dtype='u1')
    for j in range(levels):
        sy = math.sqrt((j+.5)/levels)
        horizontal = math.sqrt(1-sy*sy)
        for k in range(around):
            angle = 2*math.pi*(k+.25+.5*(j%2))/around
            d = -2*np.array([math.cos(angle),math.sin(angle)])
            mask = Image.new('L',shape)
            pen = ImageDraw.Draw(mask)
            for rings,a,b,edge,top,base in volumes:
                if base>=reach*sy:
                    continue
                near = d*(horizontal*base/sy)
                far = d*(horizontal*min(reach,top/sy))
                if base>0:
                    face(mask,rings,near)  # suspended roofs also have a soffit
                # A swept outline plus its starting face covers prisms of any
                # profile, including holes. Grounded interiors are hidden below.
                outer = edge[:,0]*d[1]-edge[:,1]*d[0] < 0
                v,w = a[outer],b[outer]
                quads = np.rint(np.stack((v+near,w+near,w+far,v+far),axis=1)).astype('i4')
                for poly in quads.reshape(-1,8).tolist():
                    pen.polygon(poly,fill=1)
            hits += np.asarray(mask)
    outside = 1-np.asarray(solid)
    def gather(a):
        return a.reshape(shape[1]//2,2,shape[0]//2,2).sum(axis=(1,3),dtype='u2')
    weight = gather(outside)
    energy = gather(outside*(around*levels-hits))
    valid = weight>0
    field = np.zeros_like(energy,dtype='f4')
    np.divide(energy,weight*(around*levels),out=field,where=valid)
    # Vertices and metre cells sometimes straddle the wall. Extend exterior
    # values through the hidden solid, rather than filtering a black underside
    # into the visible pavement. This does not change any measured sample.
    while valid.any() and not valid.all():
        m = np.pad(valid.astype('u1'),1)
        f = np.pad(field,1)
        count = m[1:-1,:-2]+m[1:-1,2:]+m[:-2,1:-1]+m[2:,1:-1]
        new = ~valid & (count>0)
        np.divide(f[1:-1,:-2]+f[1:-1,2:]+f[:-2,1:-1]+f[2:,1:-1],
                  count,out=field,where=new)
        valid |= new
    # Five bits suffice for interpolated vertex irradiance (<=1.7% error).
    return np.rint(np.rint(np.clip(field,0,1)*31)*(255/31)).astype('u1')


class Skyline:
    def __init__(self,low,buildings):
        self.low = low
        # The metre raster is confined to the compiler. Taller outlines win
        # at shared pixels. Interior rings admit light to the courtyard.
        image = Image.new('L',tuple(-2*np.asarray(low)))
        draw = ImageDraw.Draw(image)
        for polygon,h,_ in sorted(buildings,key=lambda row:-row[0].area):
            def coords(loop):
                return list(map(tuple,(np.asarray(loop.coords)-low).round().astype(int).tolist()))
            draw.polygon(coords(polygon.exterior),min(255,round(h)))
            for ring in polygon.interiors:
                draw.polygon(coords(ring),0)
        self.heights = np.asarray(image)
        angles = np.arange(8)*np.pi/4
        self.rays = [(float(x),float(z)) for x,z in zip(np.cos(angles),np.sin(angles))]

    def samples(self,v,city):
        x,z = v[:,0]-self.low[0],v[:,2]-self.low[1]
        height = np.maximum(0,v[:,1]-city.elevation(v[:,[0,2]]))
        total = np.zeros(len(x))
        blocked = np.zeros(len(x))
        for dx,dz in self.rays:
            # Back-facing samples belong to the wall's own solid.
            weight = np.maximum(0,v[:,3]*dx+v[:,5]*dz+np.maximum(0,v[:,4]))
            horizon = np.zeros(len(x))
            for distance in (2,6,14):
                ix = np.clip(np.rint(x+distance*dx),0,self.heights.shape[1]-1).astype(int)
                iz = np.clip(np.rint(z+distance*dz),0,self.heights.shape[0]-1).astype(int)
                horizon = np.maximum(horizon,(self.heights[iz,ix]-height)/distance)
            blocked += weight*horizon/np.sqrt(1+horizon*horizon)
            total += weight
        visibility = 1-.66*blocked/np.maximum(.001,total)
        visibility *= 1-.25*np.maximum(0,-v[:,4])
        # Quantization improves compression in large areas of uniform sky.
        color = np.ones((len(v),4),dtype='<f4')
        color[:,:3] = (np.round(visibility*32)/32)[:,None]
        return color


class ArcadeLight:
    """The port's 64-direction aperture integral in a frame with +Z inward."""
    index = np.arange(64)
    radius = np.sqrt((index+.5)/64)
    rays = np.stack([radius*np.cos(index*2.39996323),radius*np.sin(index*2.39996323),
                     np.sqrt(1-radius**2)],axis=1)

    def __init__(self,plan):
        self.plan = plan
        self.origin = np.array([plan.left[0],plan.street+.13,plan.left[1]])
        u,v = plan.along
        self.axes = np.array([[u,0,-v],[0,1,0],[v,0,u]])
        self.height = plan.storey-.13
        self.right = plan.width-.4
        self.posts = np.asarray(plan.columns)

    def visibility(self,vertices):
        p = (vertices[:,:3]-self.origin)@self.axes
        # The new streets follow grade. Clamp the ground contact samples to
        # the nominal aperture rather than extending it into the foundation.
        n = np.rint(vertices[:,3:6]@self.axes)
        floor = n[:,1]>.5
        p[floor,1] = 0
        p[:,1] = np.clip(p[:,1],0,self.height)
        x,y,z = p.T
        light = np.ones(len(x))
        for normal in np.unique(n,axis=0):
            ids = np.flatnonzero(np.all(n==normal,axis=1) & (z>.008))
            if not len(ids):
                continue
            guide = [0,0,-1] if abs(normal[2])<.9 else [1,0,0]
            a = np.cross(guide,normal)
            d = self.rays @ np.stack([a,np.cross(normal,a),normal])
            weight = np.where(d[:,1]>=0,1,.24)
            outward = d[:,2]<-.0001
            slope = d[outward,:2]/-d[outward,2:]
            # Evaluate only directions that can reach the open street.
            qx = x[ids,None]+z[ids,None]*slope[:,0]
            qy = y[ids,None]+z[ids,None]*slope[:,1]
            seen = (qx>=.4-.015)&(qx<=self.right+.015)&(qy>=-.015)&(qy<=self.height+.015)
            light[ids] = .16+.84*(seen*weight[outward]).sum(axis=1)/weight.sum()
        # Solid contacts: integrate the nearest projected face over a
        # short radius. Exclude the receiver itself and soften the cutoff.
        dx = np.maximum(0,np.abs(x[:,None]-self.posts).min(axis=1,initial=np.inf)-self.plan.column_half)
        dz = np.maximum(0,np.abs(z-self.plan.column_depth)-self.plan.column_half)
        jamb = np.maximum(0,np.minimum(x-.4,self.right-x))
        rear = np.maximum(0,self.plan.recess.depth-z)
        ends = np.minimum(y,self.height-y)
        contact = np.where(abs(n[:,1])>.5,np.minimum(jamb,np.minimum(rear,np.hypot(dx,dz))),
                           np.minimum(ends,np.where(abs(n[:,2])>.5,jamb,rear)))
        light *= 1-.52*np.square(np.maximum(0,1-contact/.72))
        return light


class ArcadePavement:
    """Refine the actual footway only where it receives arcade shadows."""
    def __init__(self,plans):
        import shapely as geo
        self.lights = [ArcadeLight(plan) for plan in plans]
        self.floors = [p.rectangle(.4,p.width-.4,-.65,p.recess.depth) for p in plans]
        self.index = geo.STRtree(self.floors)

    def samples(self,index):
        # Sample in the frame of the arcade rather than at draw vertices.
        light = self.lights[index]
        p = light.plan
        n = math.ceil(p.width*4)+1
        x,z = np.meshgrid(np.arange(n)*.25,np.arange(14)*.25-.65)
        world = p.left+x.reshape(-1,1)*p.along+z.reshape(-1,1)*p.inward
        v = np.zeros((len(world),6))
        v[:,[0,2]],v[:,4] = world,1
        return n,np.rint(light.visibility(v)*255).astype('u1').tobytes()
