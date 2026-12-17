"""Transit variants with asymmetric boarding bays and shared inset seals."""
import json
import math
from .box import HalfBox, inset_loop, edges, triangles
from .vectors import cross, dot, sub
from .mesh import Mesh, vehicle_asset
from panel_car_ao import bake


class Bus:
    body = 'bus'
    cargo = False
    radius = .43
    tire = .25

    def __init__(self, number, length, width, height, axle, bays):
        self.number = number
        self.end = length/2
        self.side = width/2
        self.top = height
        self.axle = axle
        self.bays = bays
        self.centers = [[s*round(self.side-.17,3),self.radius,z] for z in (-axle,axle) for s in (-1,1)]
        self.hinge = [self.side,0,round(-self.end+self.corner,3)]

    @staticmethod
    def fit(point):
        return point

    # The front door hinge is tangent to the corner of the coachwork.
    corner = .16

    @staticmethod
    def rim(w,e,y,radius,steps,angle=0,center=0):
        """Four tangent arcs in plan, with normals rolled up toward the crown."""
        row = []
        for j,(sx,sz) in enumerate(((1,1),(-1,1),(-1,-1),(1,-1))):
            for i in range(steps+1):
                a = (j+i/steps)*math.pi*.5
                u,v = math.cos(a),math.sin(a)
                point = (sx*(w-radius)+u*radius,y,center+sz*(e-radius)+v*radius)
                normal = (u*math.cos(angle),math.sin(angle),v*math.cos(angle))
                row.append((point,normal))
        return row

    @staticmethod
    def band(m,low,high,tile,edges):
        for i in edges:
            j = (i+1)%len(low)
            points,normals = zip(low[i],low[j],high[j],high[i])
            m.polygon(tile,points,normals[0],normals=normals)

    @staticmethod
    def cap(m,row,center):
        for i,(p,_) in enumerate(row):
            m.polygon('ivory',[center,row[i-1][0],p],(0,1,0))

    def coachwork(self,m,glass):
        w,e,h,r = self.side,self.end,self.top,self.corner
        steps = 2 if m.distant else 3
        last = self.rim(w,e,.29,r,steps)
        edges = range(len(last))
        corners = [i for i in edges if (i+1)%(steps+1)]
        sides = corners + [2*steps+1,4*steps+3]

        # Wrap the belt line around the pillars, leaving the ends above
        # the windshield free for the destination boxes.
        for y,tile in [(1,'paint'),(1.10,'ivory'),(1.17,'paint'),(glass,'ivory'),
                       (glass+.06,'ivory'),(glass+.14,'paint'),(h-.32,'ivory')]:
            row = self.rim(w,e,y,r,steps)
            self.band(m,last,row,tile,corners if y<=glass else sides)
            last = row

        # The cap rolls over on all four sides. Keep the corner radius
        # through the bend so the highlight sweeps around the whole body.
        segments = 3 if m.distant else 6
        for j in range(1,segments+1):
            a = j*math.pi*.5/segments
            inset = 1-math.cos(a)
            row = self.rim(w-.42*inset,e-.42*inset,h-.32+.32*math.sin(a),r,steps,a)
            self.band(m,last,row,'ivory',edges)
            last = row
        self.cap(m,last,(0,h+.075,0))

    def condenser(self,m):
        h = self.top
        last = self.rim(.82,1.35,h-.01,.16,2,center=.6)
        for degrees in ([45,90] if m.distant else [30,60,90]):
            a = math.radians(degrees)
            inset = .18*(1-math.cos(a))
            row = self.rim(.82-inset,1.35-inset,h+.18*math.sin(a),.16,2,a,.6)
            self.band(m,last,row,'ivory',range(len(last)))
            last = row
        self.cap(m,last,(0,h+.18,.6))
        if not m.distant:
            for z in (.05,1.15):
                cover = self.rim(.54,.39,h+.184,.25,3,center=z)
                m.polygon('rubber',[p for p,_ in cover],(0,1,0))
                for i in range(-2,3):
                    x = .15*i
                    m.polygon('chrome',[(x+dx,h+.19,z+dz) for dx,dz in
                              [(-.015,-.39),(.015,-.39),(.015,.39),(-.015,.39)]],(0,1,0))

    def floor(self,m,door):
        # The floor follows the inside of the wheel housings and the
        # stairwell. Keep the underbody UVs continuous across the cuts.
        w,e = self.side,self.end
        a = self.axle
        def slab(left,right,start,end):
            corners = [(left,start),(right,start),(right,end),(left,end)]
            m.polygon('floor',[(x,.30,z) for x,z in corners],(0,-1,0),
                      recipe=[(.5-x/(2*w),.5-z/(2*e)) for x,z in corners])
            m.polygon('rubber',[(x,.61,z) for x,z in corners],(0,1,0))
        inside = w-.43
        slab(-inside,inside,-e,e)
        slab(-w,-inside,-e+self.corner,-a-.51)
        slab(inside,w,door,-a-.51)
        for left,right in ((-w,-inside),(inside,w)):
            slab(left,right,-a+.51,a-.51)
            slab(left,right,a+.51,e-self.corner)

    @staticmethod
    def pane(m,point,out,left,right,bottom,top,radius):
        """Fill the rectangular opening around a curved rubber window seal."""
        outline = []
        steps = 1
        for i,(x,y) in enumerate(((left,bottom),(right,bottom),(right,top),(left,top))):
            cx = x+radius if x==left else x-radius
            cy = y+radius if y==bottom else y-radius
            arc = []
            for j in range(steps+1):
                a = (i+2+j/steps)*math.pi*.5
                arc.append(point(cx+radius*math.cos(a),cy+radius*math.sin(a)))
            m.polygon('rubber',[point(x,y)]+arc,out)
            outline.extend(arc)
        # Keep the seal and pane on the same hinge in the boarding bay.
        if dot(cross(sub(outline[1],outline[0]),sub(outline[2],outline[0])),out)<0:
            outline.reverse()
        if not m.distant:
            glass = inset_loop(outline,.024,.016)
            for (p,q),(a,b) in zip(edges(outline),edges(glass)):
                m.polygon('rubber',[p,q,b,a],out)
            outline = glass
        m.polygon('window',outline,out)

    def skirt(self, mesh, sign, start):
        """Cut the same half-box as a car, stopping short of the entry steps."""
        box = HalfBox(self.side, start, self.end-self.corner, .29, 1, mesh.distant, tuck=0)
        for label, z in (("frontWell",-self.axle),("rearWell",self.axle)):
            box.wheel_well(label,z,self.radius,self.side-.43,4 if mesh.distant else 8,
                           opening=.51,flare=False)
        for name, polygon in box.faces.items():
            if name == "side":
                tile = "paint"
            elif not mesh.distant and "Well." in name:
                tile = "rubber"
            else:
                continue
            for tri in triangles(polygon):
                a,b,c = [(sign*x,y,z) for x,y,z in (polygon[i] for i in tri)]
                normal = cross(sub(b,a),sub(c,a))
                mesh.polygon(tile,[a,b,c],tuple(sign*v for v in normal))

    def shell(self, distant):
        m = Mesh(self,distant)
        w,e,h = self.side,self.end,self.top
        sill = 1.17
        glass = h-.62
        self.coachwork(m,glass)
        corner = self.corner
        door = self.hinge[2]+1
        for sign in (-1,1):
            x = w*sign
            def side(tile,z0,z1,y0,y1):
                m.polygon(tile,[(x,y0,z0),(x,y0,z1),(x,y1,z1),(x,y1,z0)],(sign,0,0))

            # Cut the sill round each tire and return the skin into the well.
            start = door if sign==1 else -e+corner
            self.skirt(m, sign, start)
            side('ivory',start,e-corner,1,1.10)
            side('paint',start,e-corner,1.10,sill)
            side('rubber',start,e-corner,sill,sill+.055)
            side('rubber',start,e-corner,glass-.05,glass)
            count = self.bays + (sign<0)
            step = (e-corner-.05-start)/count
            side('rubber',e-corner-.05,e-corner,sill+.055,glass-.05)
            for i in range(count):
                a = start+i*step
                side('rubber',a,a+.066,sill+.055,glass-.05)
                self.pane(m,lambda z,y:(x,y,z),(sign,0,0),a+.066,a+step,sill+.055,glass-.05,.105)
                if not distant:
                    rail = glass-.29
                    side('rubber',a+.066,a+step,rail-.025,rail+.025)
                    side('chrome',a+.066,a+step,rail+.025,rail+.045)
                    side('rubber',a+step*.52,a+step*.52+.035,rail+.045,glass-.05)
            if sign==1:
                m.panel = 'frontRight'
                side('rubber',door-1,door,.29,.50)
                side('rubber',door-1,door,glass-.08,glass)
                for a in (door-1,door-.5):
                    side('rubber',a,a+.05,.50,glass-.08)
                    self.pane(m,lambda z,y:(x,y,z),(sign,0,0),a+.05,a+.45,.50,glass-.08,.075)
                    side('rubber',a+.45,a+.50,.50,glass-.08)
                side('rubber',door-1,door,sill,sill+.06)
                m.panel = None
                if not distant:
                    for j in range(2):
                        m.prism('rubber',w-.14-.23*j,.32+.14*j,door-.5,.25,.06,1)
                        m.prism('chrome',w-.018-.23*j,.345+.14*j,door-.5,.02,.025,.97)
            # Keep the aluminium panels visible as the silhouette simplifies.
            span = self.axle-.56
            for i in range(5):
                y = .4+i*.074
                slopes = [(.01,.06,.012,.012)] if distant else [(0,.024,0,.017),(.024,.066,.017,0)]
                for y0,y1,d0,d1 in slopes:
                    m.polygon('chrome',[(x+sign*d,y+v,z) for d,v,z in
                              [(d0,y0,-span),(d0,y0,span),(d1,y1,span),(d1,y1,-span)]],(sign,0,0))
            if not distant:
                m.prism('chrome',x*1.08,glass-.06,-e+.22,.25,.04,.05)
                m.prism('rubber',x*1.16,glass-.20,-e+.22,.16,.34,.09)
                m.prism('chrome',x*1.16,glass-.20,-e+.27,.13,.29,.02)
                for y in (.55,.64,.73,.82):
                    side_x = x+sign*.012
                    m.polygon('rubber',[(side_x,b,a) for a,b in
                              [(e-1,y),(e-.24,y),(e-.24,y+.04),(e-1,y+.04)]],(sign,0,0))

            for direction in (-1,1):
                z = direction*e
                def end(tile,a,b,y0,y1,depth=0):
                    m.polygon(tile,[(sign*u,v,z+direction*depth) for u,v in
                              [(a,y0),(b,y0),(b,y1),(a,y1)]],(0,0,direction))
                width = w-corner
                end('paint',0,width,.29,.61)
                if direction<0:
                    end('fascia',0,width,.61,.86)
                elif sign==1:
                    end('tail',-width,width,.61,.86)
                end('paint',0,width,.86,1)
                end('ivory',0,width,1,1.10)
                end('paint',0,width,1.10,sill)
                end('rubber',0,width,sill,sill+.06)
                end('rubber',0,.025,sill+.06,glass)
                end('rubber',width-.045,width,sill+.06,glass)
                end('rubber',.025,width-.045,glass-.04,glass)
                self.pane(m,lambda u,y:(sign*u,y,z),(0,0,direction),
                          .025,width-.045,sill+.06,glass-.04,.135)
                end('rubber',0,width-.20,glass,glass+.30)
                end('ivory',width-.20,width,glass,glass+.30)
                if not distant:
                    end('chrome',.42,w-.21,.46,.49,.073)
                    end('rubber',width-.17,width-.03,glass+.10,glass+.20,.007)
                    end('amber',width-.15,width-.05,glass+.12,glass+.18,.011)
                    if direction<0:
                        # Two wipers resting diagonally against the split glass.
                        for a,b,y0,y1 in [(.15,.55,sill+.025,sill+.16),(.27,.83,sill+.095,sill+.24)]:
                            m.polygon('rubber',[(sign*u,v,z-.015) for u,v in
                                      [(a,y0),(b,y1),(b,y1+.026),(a,y0+.026)]],(0,0,-1))
                # Amber segment display reads from the street on either end.
                def segment(a,b,c,d):
                    end('amber',direction*sign*a,direction*sign*b,glass+c,glass+d,.01)
                if sign==1:
                    for y in (.042,.222):
                        segment(-.24,-.08,y,y+.03)
                    for a in (-.24,-.11):
                        segment(a,a+.03,.07,.224)
                elif self.number==1:
                    segment(.14,.18,.042,.252)
                else:
                    for y in (.042,.132,.222):
                        segment(.08,.24,y,y+.03)
                    segment(.08,.11,.07,.134)
                    segment(.21,.24,.16,.225)

        for s in (-1,1):
            m.prism('rubber',0,.44,s*e,w*2-.12,.18,.14,0 if distant else .03)
        for side in (-1,1):
            # The wheel housings close off the wells above the cabin floor.
            for axle in (-self.axle,self.axle):
                inside = side*(w-.43)
                m.polygon('rubber',[(inside,y,axle+z) for z,y in
                          [(-.51,.61),(.51,.61),(.51,.96),(-.51,.96)]],(-side,0,0))
                m.polygon('rubber',[(a,.96,axle+z) for a,z in
                          [(inside,-.51),(inside,.51),(w*side,.51),(w*side,-.51)]],(0,1,0))
        if self.number==2:
            self.condenser(m)
        self.floor(m,door)
        m.prism('rubber',-.45,1.17,-e+.23,1.14,.20,.43)
        for s in (-1,1):
            for i in range(self.bays+1):
                z = -e+1.3+i*(2*e-1.85)/self.bays
                if i==0 and s==1:
                    continue
                x = (w-.46)*s
                if distant:
                    m.polygon('fabric',[(x+a,y,z) for a,y in [(-.34,.93),(.34,.93),(.34,1.56),(-.34,1.56)]],(0,0,-1))
                else:
                    m.prism('fabric',x,1.26,z,.68,.63,.11)
                    m.prism('fabric',x,.95,z-.22,.68,.12,.44)
                    m.polygon('rubber',[(x+a,y,z-.18) for a,y in
                              [(-.23,.61),(.23,.61),(.23,.90),(-.23,.90)]],(0,0,1))
                    if i%2==1:
                        m.prism('chrome',s*.34,(glass+.61)/2,z,.039,glass-.61,.039)
        parts = list(m.parts.values())
        bake(parts,self.centers,self.radius,self.tire)
        return parts

    def cook(self, folder):
        name = 'bus'+str(self.number)
        near,far = self.shell(False),self.shell(True)
        hinge = dict(name='frontRight',pivot=self.hinge,axis=[0,1,0],radians=-1.52)
        asset = vehicle_asset([hinge],self.centers,self.radius,self.tire,near,far)
        (folder/(name+'.json')).write_text(json.dumps(asset,separators=(',',':'))+'\n')
        print(name,*(sum(len(p['indices']) for p in lod)//3 for lod in (near,far)))
        return dict(id=name,centers=self.centers,radius=self.radius,halfSize=[self.side,round(self.end+.07,3)],
                    seat=[-.62,1.02,round(-self.end+1,3)],hinge=self.hinge[::2])


def buses(folder):
    fleet = [Bus(1,6.8,2.22,2.82,1.59,4),Bus(2,8.2,2.42,3.04,2.08,6)]
    (folder/'buses.json').write_text(json.dumps([bus.cook(folder) for bus in fleet],indent=2)+'\n')
