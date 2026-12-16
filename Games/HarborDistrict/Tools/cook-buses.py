#!/usr/bin/env python3
"""Build the two Harbor transit bodies in the panel vehicle format."""
import json
from pathlib import Path
from panel_car.mesh import Mesh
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
        self.hinge = [self.side,0,round(-self.end+.16,3)]

    @staticmethod
    def fit(point):
        return point

    def shell(self, distant):
        m = Mesh(self,distant)
        w,e,h = self.side,self.end,self.top
        sill = 1.17
        glass = h-.43
        door = self.hinge[2]+1
        for sign in (-1,1):
            x = w*sign
            def side(tile,z0,z1,y0,y1):
                m.polygon(tile,[(x,y0,z0),(x,y0,z1),(x,y1,z1),(x,y1,z0)],(sign,0,0))

            # Cut the sill round each tire and return the skin into the well.
            start = door if sign==1 else -e+.12
            edge = start
            for z in (-self.axle,self.axle):
                arch = [(-.51,.29),(-.51,.55),(-.36,.81),(0,.96),(.36,.81),(.51,.55),(.51,.29)]
                side('paint',edge,z-.51,.29,1)
                for (a,y),(b,v) in zip(arch,arch[1:]):
                    if a!=b:
                        m.polygon('paint',[(x,y,z+a),(x,v,z+b),(x,1,z+b),(x,1,z+a)],(sign,0,0))
                    if not distant:
                        m.polygon('rubber',[(x,y,z+a),(x,v,z+b),(.76*x,v,z+b),(.76*x,y,z+a)],
                                  (0,.43-(v+y)/2,-(a+b)/2))
                edge = z+.51
            side('paint',edge,e-.12,.29,1)
            side('ivory',start,e-.12,1,1.10)
            side('paint',start,e-.12,1.10,sill)
            side('rubber',start,e-.12,sill,sill+.055)
            side('rubber',start,e-.12,glass-.05,glass)
            side('ivory',-e+.12,e-.12,glass,h-.08)
            count = self.bays + (sign<0)
            step = (e-.12-start)/count
            for i in range(count):
                a = start+i*step
                side('rubber',a,a+.066,sill+.055,glass-.05)
                side('window',a+.066,a+step,sill+.055,glass-.05)
                if not distant:
                    m.prism('rubber',x,glass-.28,a+step/2,.022,.035,step)
            if sign==1:
                side('ivory',-e+.12,-e+.16,.29,glass)
                m.panel = 'frontRight'
                side('rubber',door-1,door,.29,.50)
                side('rubber',door-1,door,glass-.08,glass)
                for a in (door-1,door-.5):
                    side('rubber',a,a+.05,.50,glass-.08)
                    side('window',a+.05,a+.45,.50,glass-.08)
                    side('rubber',a+.45,a+.50,.50,glass-.08)
                side('rubber',door-1,door,sill,sill+.06)
                m.panel = None
                if not distant:
                    for j in range(2):
                        m.prism('rubber',w-.14-.23*j,.32+.14*j,door-.5,.25,.06,1)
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
                m.polygon('ivory',[(x,y,z-direction*.12) if outer else (x-sign*.12,y,z)
                          for y,outer in [(.29,True),(.29,False),(h-.08,False),(h-.08,True)]],
                          (sign,0,direction))
                end('paint',0,w-.12,.29,.61)
                end('fascia' if direction<0 else 'tail',0,w-.12,.61,.86)
                end('paint',0,w-.12,.86,sill)
                end('rubber',0,w-.12,sill,sill+.07)
                end('window',0,w-.12,sill+.07,glass)
                end('rubber',0,w-.12,glass,h-.14)
                end('ivory',0,w-.12,h-.14,h-.08)
                if not distant:
                    end('rubber',0,.025,sill+.07,glass,.012)
                    end('chrome',.42,w-.21,.46,.49,.073)
                    end('chrome',w-.32,w-.22,h-.13,h-.08,.018)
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
            m.prism('rubber',0,.44,s*e,w*2-.12,.18,.14,.03)
        m.prism('ivory',0,h-.04,0,2*w,.08,e*2,.12)
        for side in (-1,1):
            x = side*(w+.003)
            m.polygon('paint',[(x,y,z) for z,y in [(-e+.12,h-.21),(e-.12,h-.21),
                       (e-.12,h-.13),(-e+.12,h-.13)]],(side,0,0))
            # The wheel housings close off the wells above the cabin floor.
            for axle in (-self.axle,self.axle):
                inside = side*(w-.43)
                m.polygon('rubber',[(inside,y,axle+z) for z,y in
                          [(-.51,.61),(.51,.61),(.51,.96),(-.51,.96)]],(-side,0,0))
                m.polygon('rubber',[(a,.96,axle+z) for a,z in
                          [(inside,-.51),(inside,.51),(w*side,.51),(w*side,-.51)]],(0,1,0))
        if self.number==2:
            m.prism('ivory',0,h+.09,.60,1.68,.18,2.7,.16)
            if not distant:
                for z in (0,1.2):
                    m.prism('rubber',0,h+.19,z,1.18,.025,.78,.28)
        m.polygon('floor',[(-w,.30,-e),(w,.30,-e),(w,.30,e),(-w,.30,e)],(0,-1,0))
        m.polygon('rubber',[(-w,.61,-e),(w,.61,-e),(w,.61,e),(-w,.61,e)],(0,1,0))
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
        asset = dict(version=3,hinges=[dict(name='frontRight',pivot=self.hinge,axis=[0,1,0],radians=-1.52)],
                     atlas='harbor-panel-sedan.jpg',solidPanelFinish=True,reflectionMap='harbor-car-reflection.jpg',
                     wheelCenters=self.centers,wheelRadius=self.radius,wheelWidth=self.tire,parts=near,farParts=far)
        (folder/(name+'.json')).write_text(json.dumps(asset,separators=(',',':'))+'\n')
        print(name,*(sum(len(p['indices']) for p in lod)//3 for lod in (near,far)))
        return dict(id=name,centers=self.centers,radius=self.radius,halfSize=[self.side,round(self.end+.07,3)],
                    seat=[-.62,1.02,round(-self.end+1,3)],hinge=self.hinge[::2])


if __name__=='__main__':
    folder = Path(__file__).resolve().parents[1]/'Data/Vehicles/Lineup'
    fleet = [Bus(1,6.8,2.22,2.82,1.59,4),Bus(2,8.2,2.42,3.04,2.08,6)]
    (folder/'buses.json').write_text(json.dumps([bus.cook(folder) for bus in fleet],indent=2)+'\n')
