"""Static sky visibility baked from the surrounding roofline, in linear vertex color."""
import math
import numpy as np
from PIL import Image, ImageDraw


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

    def ground_light(self):
        # Shared metre samples keep lighting continuous across cell edges.
        h = np.pad(self.heights.astype('f4'),14,mode='edge')
        blocked = np.zeros_like(self.heights,dtype='f4')
        rows,cols = self.heights.shape
        for dx,dz in self.rays:
            slope = np.zeros_like(blocked)
            for distance in (2,6,14):
                x,z = 14+round(dx*distance),14+round(dz*distance)
                np.maximum(slope,h[z:z+rows,x:x+cols]/distance,out=slope)
            blocked += slope/np.sqrt(1+slope*slope)
        return np.pad(np.rint(255*(1-.66*blocked/8)).astype('u1'),((0,1),(0,1)),mode='edge')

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
