"""Cook the elevated route's stainless coach with the bus mesh and AO tools."""
import json
import math
from pathlib import Path

from panel_car_ao import bake
from .coachwork import pane, rim
from .mesh import Mesh
from .rail_finish import (DOOR_CENTERS, DOOR_HALF, END, EQUIPMENT, HALF_LENGTH, HALF_WIDTH,
                          ROOF, SIDE, SILL, TOP, UNDERFRAME, bake as bake_finish, uv)


class Coach:
    body = "rail"
    corner = .26
    shoulder = 2.95
    bogies = (-4.94,4.94)
    axle_spacing = 1.58
    half_gauge = .718

    @staticmethod
    def fit(point):
        return point

    @staticmethod
    def side_uv(point,sign):
        _,y,z = point
        return uv(SIDE,.5-sign*z/(2*HALF_LENGTH),(TOP-y)/(TOP-SILL))

    @staticmethod
    def end_uv(point,sign):
        x,y,_ = point
        return uv(END,.5+sign*x/(2*HALF_WIDTH),(TOP-y)/(TOP-SILL))

    @staticmethod
    def roof_uv(point):
        x,_,z = point
        return uv(ROOF,.5+z/(2*HALF_LENGTH),.5+x/(2*HALF_WIDTH))

    def sides(self,mesh):
        w,e = HALF_WIDTH,HALF_LENGTH-self.corner
        for sign in (-1,1):
            outward = (sign,0,0)
            def at(z,y):
                return (w*sign,y,z)
            def panel(a,b,low,high):
                points = [at(z,y) for z,y in ((a,low),(b,low),(b,high),(a,high))]
                mesh.polygon("atlas",points,outward,recipe=[self.side_uv(p,sign) for p in points])
            windows = [(-6.77,-5.58,2.01,2.70),(5.58,6.77,2.01,2.70)]
            for center in (-2.32,2.32):
                for shift in (-.69,.69):
                    windows.append((center+shift-.60,center+shift+.60,2.02,2.70))
            for z in DOOR_CENTERS:
                for side in (-1,1):
                    center = z+side*DOOR_HALF/2
                    windows.append((center-.259,center+.259,2.04,2.65))
            cursor = -e
            for a,b,low,high in sorted(windows):
                panel(cursor,a,SILL,self.shoulder)
                panel(a,b,SILL,low)
                panel(a,b,high,self.shoulder)
                pane(mesh,at,outward,a,b,low,high,.092)
                cursor = b
            panel(cursor,e,SILL,self.shoulder)

    def ends(self,mesh):
        w,e = HALF_WIDTH-self.corner,HALF_LENGTH
        for sign in (-1,1):
            outward = (0,0,sign)
            def at(x,y):
                return (x,y,e*sign)
            def panel(a,b,low,high):
                points = [at(x,y) for x,y in ((a,low),(b,low),(b,high),(a,high))]
                mesh.polygon("atlas",points,outward,recipe=[self.end_uv(p,sign) for p in points])
            cursor = -w
            for a,b in [(-1.03,-.39),(-.22,.22),(.39,1.03)]:
                panel(cursor,a,SILL,self.shoulder)
                panel(a,b,SILL,2.02)
                panel(a,b,2.70,self.shoulder)
                pane(mesh,at,outward,a,b,2.02,2.70,.086)
                cursor = b
            panel(cursor,w,SILL,self.shoulder)
            mesh.prism("rubber",0,.66,sign*(e+.11),.47,.26,.38,.04)
            mesh.prism("chrome",0,.64,sign*(e+.27),.22,.145,.16,.03)

    def shell(self,mesh):
        w,e,r = HALF_WIDTH,HALF_LENGTH,self.corner
        steps = 2 if mesh.distant else 3
        low = rim(w,e,SILL,r,steps)
        high = rim(w,e,self.shoulder,r,steps)

        def band(a,b,edge,mapping):
            j = (edge+1)%len(a)
            points,normals = zip(a[edge],a[j],b[j],b[edge])
            mesh.polygon("atlas",points,normals[0],normals=normals,recipe=[mapping(p) for p in points])

        for i in range(len(low)):
            if (i+1)%(steps+1):
                nx,_,nz = low[i][1]
                if abs(nx)>=abs(nz):
                    band(low,high,i,lambda p:self.side_uv(p,math.copysign(1,nx)))
                else:
                    band(low,high,i,lambda p:self.end_uv(p,math.copysign(1,nz)))
        # A continuous shoulder rolls in above the cab and windows.
        angles = (45,90) if mesh.distant else (22.5,45,67.5,90)
        for degrees in angles:
            a = math.radians(degrees)
            f = 1-math.cos(a)
            row = rim(w-.33*f,e-.25*f,self.shoulder+.36*math.sin(a),r,steps,a)
            for i in range(len(row)):
                band(high,row,i,self.roof_uv)
            high = row
        points = [p for p,_ in high]
        mesh.polygon("atlas",points,(0,1,0),recipe=[self.roof_uv(p) for p in points])
        points = [p for p,_ in low]
        mesh.polygon("atlas",points,(0,-1,0),
                     recipe=[uv(UNDERFRAME,.5-z/(2*e),.5+x/(2*w)) for x,y,z in points])

    def equipment(self,mesh):
        def cage(z):
            lo,hi = rim(.78,1.02,3.30,.16,1,center=z),rim(.72,.96,3.51,.15,1,center=z)
            def mapping(p):
                x,_,v = p
                return uv(EQUIPMENT,.5+(v-z)/2.04,.5+x/1.56)
            for i in range(len(lo)):
                j = (i+1)%len(lo)
                points,normals = zip(lo[i],lo[j],hi[j],hi[i])
                mesh.polygon("atlas",points,normals[0],recipe=[mapping(p) for p in points])
            points = [p for p,_ in hi]
            mesh.polygon("atlas",points,(0,1,0),recipe=[mapping(p) for p in points])

        for z in (-2.72,2.72):
            cage(z)
        mesh.prism("rubber",0,.55,0,1.7,.34,4.9,.12)

    def bogie(self,mesh):
        mesh.prism("rubber",0,.41,0,1.23,.29,2.27,.09)
        for side in (-1,1):
            # The side beam fits between the exposed wheels.
            mesh.prism("rubber",side*.82,.49,0,.18,.26,.92,0 if mesh.distant else .07)
            for axle in (-self.axle_spacing/2,self.axle_spacing/2):
                steps = 8 if mesh.distant else 12
                def circle(x,r):
                    return [(side*x,.38+r*math.cos(i*math.tau/steps),axle+r*math.sin(i*math.tau/steps))
                            for i in range(steps)]
                inner,outer = circle(self.half_gauge-.095,.38),circle(self.half_gauge+.095,.38)
                for i in range(steps):
                    j = (i+1)%steps
                    face = (inner[i],inner[j],outer[j],outer[i])
                    mesh.polygon("rubber",face,(0,outer[i][1]-.38,outer[i][2]-axle))
                mesh.polygon("chrome",outer,(side,0,0))
                if not mesh.distant:
                    mesh.polygon("rubber",circle(self.half_gauge+.106,.22),(side,0,0))

    @staticmethod
    def cabin(mesh):
        mesh.prism("rubber",0,.94,0,2.66,.08,14.01)
        for side in (-1,1):
            for z in (-3.15,-1.61,1.61,3.15):
                x = side*1.10
                if mesh.distant:
                    points = [(x,y,z+a) for a,y in [(-.59,1.26),(.59,1.26),(.59,2.02),(-.59,2.02)]]
                    mesh.polygon("fabric",points,(-side,0,0))
                else:
                    mesh.prism("fabric",x,1.64,z,.14,.72,1.18)
                    mesh.prism("fabric",side*.88,1.24,z,.48,.12,1.18)
        # Divide the cab from the saloon so the opposite windscreens do
        # not read as empty holes when seen from the elevated curve.
        for sign in (-1,1):
            mesh.prism("rubber",0,1.70,sign*6.02,2.48,1.54,.06)

    def cook_lod(self,distant):
        mesh = Mesh(self,distant)
        self.shell(mesh)
        self.sides(mesh)
        self.ends(mesh)
        self.equipment(mesh)
        self.cabin(mesh)
        parts = list(mesh.parts.values())
        truck = Mesh(self,distant)
        self.bogie(truck)
        bogie = list(truck.parts.values())
        mounted = [[dict(p,positions=[v+z if i%3==2 else v for i,v in enumerate(p["positions"])])
                    for p in bogie] for z in self.bogies]
        # Bake against the complete car and the railhead plane, then reuse
        # the two trucks' mean shade on their shared pivoting geometry.
        bake(parts+mounted[0]+mounted[1],[],.38,0)
        for part,front,rear in zip(bogie,*mounted):
            part["ambientOcclusion"] = [round((a+b)/2,3) for a,b in
                                        zip(front["ambientOcclusion"],rear["ambientOcclusion"])]
        return parts,bogie


def rail_coach(folder):
    folder.mkdir(parents=True,exist_ok=True)
    coach = Coach()
    near,near_bogie = coach.cook_lod(False)
    far,far_bogie = coach.cook_lod(True)
    data = dict(version=2,pitch=15.1,bogies=Coach.bogies,axleSpacing=Coach.axle_spacing,
                halfGauge=Coach.half_gauge,parts=near,farParts=far,bogieParts=near_bogie,farBogieParts=far_bogie)
    path = folder/"loop-coach.json"
    path.write_text(json.dumps(data,separators=(",",":"))+"\n")
    photo = Path(__file__).resolve().parents[5]/"Plugins/Buildings/Textures/Architecture/metal_plate_02.jpg"
    bake_finish(photo,folder/"loop-coach.png")
    print("loop-coach",*(sum(len(p["indices"]) for p in body+2*truck)//3
                         for body,truck in ((near,near_bogie),(far,far_bogie))))
