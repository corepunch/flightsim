"""Headless layout and game-rules contracts for the local Cold Return deck."""
import json
from pathlib import Path
import math
import sys
import unittest

GAME = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/"tools"))
import cold_return
from cold_return_floor import TRIMS

plan=json.loads(cold_return.PLAN.read_text())
world=cold_return.expand(plan)
# Retain the original deck clearance check for the widest authored robot.
clearance=1.22


def blocked(a,b,radius,barriers=()):
    # Sample the tactical movement plane above the floor trim.
    for x,y,z,X,Y,Z in (*world["solids"],*barriers):
        if not y <= .18 <= Y: continue
        enter,leave=0,1
        for p,q,lo,hi in zip(a,b,(x-radius,z-radius),(X+radius,Z+radius)):
            if abs(q-p)<1e-8:
                if not lo<=p<=hi: break
            else:
                u,v=(lo-p)/(q-p),(hi-p)/(q-p)
                enter,leave=max(enter,min(u,v)),min(leave,max(u,v))
                if enter>leave: break
        else: return True
    return False


def walk(points,radius):
    return not any(blocked(a,b,radius) for a,b in zip(points,points[1:]))


def inside(p, deck=None):
    return any(L<p[0]<R and F<p[1]<N for L,F,R,N in (world["deck"] if deck is None else deck))


def nav_corners(radius):
    points=[]
    d=radius+.28
    for i in world["navBoxes"]:
        x,y,z,X,Y,Z=world["solids"][i]
        if not y<=.18<=Y: continue
        for p in ((u,v) for u in (x-d,X+d) for v in (z-d,Z+d)):
            if (inside(p) and not blocked(p,p,radius)
                and not any(math.dist(p,q)<.001 for q in points)):
                points.append(p)
    return points


def reachable(start,goal,radius,barriers=()):
    points=[start,goal,*nav_corners(radius)]
    todo,visited=[0],{0}
    while todo:
        i=todo.pop()
        for j,q in enumerate(points):
            if j in visited or blocked(points[i],q,radius,barriers): continue
            if j==1: return True
            todo.append(j);visited.add(j)
    return False


def is_walk_surface(row):
    return (row[0].startswith("andromeda-floor/") and row[1]=="box" and row[6]==0) or row[1]=="deckTrim"


class ColdReturn(unittest.TestCase):
    def test_native_route_requires_finite_gate_planes_and_reversed_middle_leg(self):
        route=world["route"]
        gates=route["gates"]
        self.assertEqual(len(gates),4)
        self.assertEqual([g[2:4] for g in gates],[[0,-1],[0,1],[0,1],[0,-1]])
        self.assertGreater(gates[2][1]-gates[1][1],18)
        self.assertGreater(gates[2][0]-gates[0][0],25)
        self.assertGreater(gates[3][0]-gates[2][0],25)
        self.assertTrue(blocked(route["arrival"][:2],route["extraction"],.48))
        for x,z,nx,nz,half,*starts in gates:
            self.assertAlmostEqual(math.hypot(nx,nz),1)
            self.assertGreater(half,clearance)
            self.assertTrue(starts and len(starts)%2==0)

    def test_hull_is_three_separate_legs_joined_only_by_opposite_ends(self):
        deck=world["deck"]
        route=world["route"]
        turns=route["turns"]
        self.assertGreater(abs(turns[0][1]-turns[1][1]),30)
        for k,span in enumerate(deck[-2:]):
            L,F,R,N=span
            self.assertGreater(R-L,24)
            self.assertTrue(inside(turns[k]))
            a,b=[g[:2] for g in route["gates"]][(0 if k==0 else 2):(2 if k==0 else 4)]
            self.assertTrue(reachable(a,b,clearance))
            x=(L+R)/2
            # A temporary partition in this one plenum severs its connection;
            # there is no walkable space between decks farther along.
            stop=[x-.09,-.1,F-.3,x+.09,2,N+.3]
            self.assertFalse(reachable(a,b,clearance,[stop]))
            self.assertFalse(blocked(turns[k],turns[k],clearance))
        for x,z in [(15,-15),(44,-15)]:
            self.assertFalse(inside((x,z)))
        for _,_,x,y,z,X,Y,Z in (r[:8] for r in world["art"] if is_walk_surface(r)):
            self.assertTrue(any(L<=x<X<=R and F<=z<Z<=N for L,F,R,N in deck))
        self.assertTrue(all(nav_corners(r) for r in (.48,.58,.73,clearance)))

    def test_arrival_spawns_gates_and_final_trigger_are_reachable(self):
        p=world["route"]["arrival"][:2]
        self.assertFalse(blocked(p,p,clearance))
        for x,z,nx,nz,h,*spawns in world["route"]["gates"]:
            q=(x-nx*.5,z-nz*.5)
            r=(x+nx*.8,z+nz*.8)
            self.assertTrue(reachable(p,q,clearance),q)
            self.assertTrue(walk([q,r],clearance),q)
            for spawn in zip(spawns[::2],spawns[1::2]):
                self.assertTrue(inside(spawn),spawn)
                self.assertFalse(blocked(spawn,spawn,clearance),spawn)
                self.assertTrue(reachable(spawn,q,clearance),spawn)
            p=r
        extraction=world["route"]["extraction"]
        self.assertTrue(reachable(p,extraction,.48))
        self.assertLess(extraction[1],world["route"]["gates"][-1][1]-.48)

    def test_pressure_freight_flank_crosses_the_closed_lock(self):
        sector=plan["sectors"][0]
        left,right,z=sector["gate"]
        _,_,freight,_=sector["door"]["freightDivider"]
        arrival=world["route"]["arrival"][:2]
        checkpoint=sector["checkpoint"]
        # Block the leaf and the service lane to isolate the freight flank.
        blocked_left=[left,0,z-.1,freight,2.4,z+.1]
        blocked_all=[left,0,z-.1,right,2.4,z+.1]
        self.assertTrue(reachable(arrival,checkpoint,.48,[blocked_left]))
        self.assertFalse(reachable(arrival,checkpoint,.48,[blocked_all]))
        self.assertTrue(reachable(arrival,sector["spawns"][-1],clearance,[blocked_left]))

    def test_no_sector_exit_can_be_bypassed_around_its_finite_gate(self):
        before=world["route"]["arrival"][:2]
        for x,z,nx,nz,h,*_ in world["route"]["gates"]:
            self.assertEqual(nx,0)
            after=(x,z+nz*.8)
            self.assertTrue(reachable(before,after,.48))
            # Blocking only the finite aperture at the radius-adjusted trigger
            # must disconnect incoming and outgoing deck, not just its center.
            plane=z+nz*.48
            plug=[x-h,-.01,plane-.065,x+h,1.35,plane+.065]
            self.assertFalse(reachable(before,after,.48,[plug]),(x,z,nz))
            # Its side walls occupy the rest of the living deck at that plane.
            span,=filter(lambda d:d[0]<=x<=d[2] and d[1]<plane<d[3],world["deck"])
            for side,extent in ((-1,x-span[0]),(1,span[2]-x)):
                for j in range(1+math.floor(max(0,extent-h)/.06)):
                    if h+.06*j>extent: continue
                    u=x+side*(h+.06*j)
                    self.assertTrue(blocked((u,z-nz*.72),(u,z+nz*.72),.48))
            before=after

    def test_bridge_is_mandatory_and_suspended_over_the_reactor(self):
        L,F,R,N=world["bridge"]
        middle=((L+R)/2,(F+N)/2)
        north=(middle[0],F-1.6); south=(middle[0],N+1.6)
        self.assertGreater(R-L,2*clearance+.8)
        self.assertTrue(walk([north,middle,south],clearance))
        a,b=[g[:2] for g in world["route"]["gates"][1:3]]
        self.assertTrue(reachable(a,b,clearance))
        z=middle[1]
        barrier=[L-.18,-.05,z-.09,R+.18,2,z+.09]
        self.assertFalse(reachable(a,b,clearance,[barrier]))
        self.assertFalse(inside((L-1,z)))
        self.assertFalse(inside((R+1,z)))
        self.assertTrue(blocked(middle,(L-1,z),.48))
        self.assertTrue(blocked(middle,(R+1,z),.48))
        self.assertTrue(any(y< -4.7 and x<L<R<X and f<=F<N<=n
                            for x,y,f,X,Y,n in world["solids"]))
        below=[r for r in world["art"] if r[:2]==[plan["materials"]["reactorSlot"],"yawFit"]]
        self.assertTrue(below and all(r[3]+r[6]/2<0 for r in below))
        # Angled views into the pit on either side and gaps between real grill bars.
        bars=[r for r in world["art"] if r[:2]==[plan["materials"]["grate"],"box"]
              and L<r[2]<r[5]<R and F<r[4]<r[7]<N]
        self.assertGreater(len(bars),12)
        self.assertLess(sum(r[7]-r[4] for r in bars),.4*(N-F))

    def test_bypass_has_two_open_arms_and_an_occluded_middle(self):
        route=plan["bypass"]; a,b=route["split"],route["rejoin"]
        self.assertTrue(blocked(a,b,clearance))
        x,z=route["arms"][0]
        self.assertTrue(walk([a,(x,a[1]),(x,z),(x,b[1]),b],clearance))
        self.assertTrue(walk([a,*route["warmTurns"],b],clearance))
        self.assertTrue(blocked(route["warmTurns"][0],route["warmTurns"][-2],clearance))
        self.assertGreater(route["arms"][1][0],a[0])  # right-pointing intake sign

    def test_sign_leads_to_warm_bypass_and_cover_blocks_crossfire(self):
        warm,=filter(lambda p:p["warm"],plan["passages"])
        cool,=filter(lambda p:not p["warm"],plan["passages"])
        sign,=filter(lambda r:r[0]=="intake",world["signs"])
        self.assertGreater(sign[3],warm["interval"][1])  # the arrow is visible before the fork
        self.assertLess(sign[1],warm["opening"][0])     # and points toward the right-hand corridor
        self.assertGreater(len(warm["ribs"]),2)
        self.assertGreater(len(cool["ribs"]),2)
        for passage,hue in ((warm,0xffa564),(cool,0x7dc7ff)):
            left,right=passage["opening"]
            loads=[s for s in world["spots"] if left<s[0]<right and s[2] in passage["ribs"]]
            self.assertEqual(len(loads),len(passage["ribs"]))
            self.assertTrue(all(s[6]==hue and abs(s[0]-s[3])>=1.8 and s[2]>s[5] for s in loads))
        # The rejoin shelter blocks fire down one diagonal but permits a
        # radius-checked flank on either arm of the intake.
        attacker=(-4.4,-27.46)
        refuge=(.5,-27.46)
        self.assertTrue(blocked(attacker,refuge,0))
        self.assertFalse(blocked(refuge,refuge,.48))
        for x,z in plan["bypass"]["arms"]:
            self.assertTrue(reachable((x,z),refuge,.48))
        exit_z=world["route"]["gates"][-1][1]
        pool=[s for s in world["spots"] if s[2]<exit_z<s[5] and s[7]>=1500]
        self.assertEqual(len(pool),2)
        shadow_lights=[world["spots"][i] for i in world["shadowSpots"]]
        self.assertEqual(len(shadow_lights),2)
        self.assertEqual({s[6] for s in shadow_lights},{0xffa564,0x7dc7ff})

    def test_canopies_leave_camera_lane_and_core_emitters_fit_the_reactor(self):
        warm,=filter(lambda p:p["warm"],plan["passages"])
        a,b=warm["opening"]; far,near=warm["interval"]
        left,right=[],[]
        for row in world["art"]:
            if row[:2]!=[plan["materials"]["bulkhead"],"box"]: continue
            _,_,x,y,z,X,Y,Z=row
            if far<=z<Z<=near and y>2.5 and Z-z>.8:
                (left if (x+X)/2<(a+b)/2 else right).append((x,X))
        self.assertGreaterEqual(len(left),2)
        self.assertGreaterEqual(len(right),2)
        self.assertGreater(min(x for x,_ in right)-max(X for _,X in left),clearance*2)
        self.assertTrue(all(c[1]<2.5 or c[2]>near or c[5]<far for c in world["solids"]))
        xa,za,xb,zb=next(k["rect"] for k in plan["blocks"] if k.get("reactor"))
        cx=plan["legCenters"][1]
        seam=2*plan["switchbacks"][0]
        a,z,A,Z=cx-xb,seam-zb,cx-xa,seam-za
        slots=[r for r in world["art"] if r[:2]==[plan["materials"]["reactorSlot"],"yawFit"]]
        self.assertGreaterEqual(len(slots),40)
        self.assertGreaterEqual(len({round(r[3],2) for r in slots}),4)
        for _,_,x,y,t,w,h,d,angle in slots:
            for u in (-w/2,w/2):
                for v in (-d/2,d/2):
                    self.assertGreater(x+u*math.cos(angle)+v*math.sin(angle),a)
                    self.assertLess(x+u*math.cos(angle)+v*math.sin(angle),A)
                    self.assertGreater(t-u*math.sin(angle)+v*math.cos(angle),z)
                    self.assertLess(t-u*math.sin(angle)+v*math.cos(angle),Z)

    def test_floor_variety_covers_full_rooms_and_fitted_lift(self):
        surface_area={}
        for row in world["art"]:
            if is_walk_surface(row):
                name,_,x,_,z,X,_,Z=row[:8]
                surface_area[name]=surface_area.get(name,0)+(X-x)*(Z-z)
        prefix="andromeda-floor/"
        floors=["pressure","intake","warm-bypass","bridge","reactor","recovery"]
        self.assertEqual({k for k in surface_area if k.startswith(prefix)},{prefix+k for k in (*floors,"loading-lane","work-pad","pressure-work","service-lane")})
        self.assertTrue(all(surface_area[prefix+k]>20 for k in floors))
        trim_fraction=sum(v for k,v in surface_area.items() if k.startswith("andromeda-trim/"))/sum(surface_area.values())
        self.assertGreater(trim_fraction,.16)
        self.assertLess(trim_fraction,.28)
        self.assertLess(surface_area["andromeda-trim/rust"],4)
        for k,minimum in {"pressure":70,"intake":150,"reactor":130,"recovery":150}.items():
            self.assertGreater(surface_area[prefix+k],minimum)
        deck_area=sum((R-L)*(N-F) for L,F,R,N in world["deck"])
        grate_area=sum((R-L)*(N-F) for L,F,R,N in plan["grates"])
        grate_area+=.62*(world["bridge"][3]-world["bridge"][1]-.64)
        self.assertAlmostEqual(sum(surface_area.values()),deck_area-grate_area,places=5)
        L,F,R,N=world["bridge"]
        for row in world["art"]:
            if row[0]==prefix+"bridge":
                self.assertTrue(L<=row[2]<row[5]<=R and F<=row[4]<row[7]<=N)
        target,=filter(lambda r:r[0]==prefix+"lift",world["art"])
        self.assertEqual(target[1],"fit")
        self.assertAlmostEqual(target[5]-target[2],target[7]-target[4])
        self.assertAlmostEqual(target[6],.028)

    def test_floor_zones_and_islands_use_meaningful_footprints(self):
        names={r["name"] for r in world["machines"]}
        self.assertTrue(all(i["name"] in names for i in plan["islands"]))
        # Test in both the first and the last leg, with the production fold.
        a,b=plan["switchbacks"]; d=plan["legCenters"][2]
        for island in (plan["islands"][0],plan["islands"][-1]):
            x,z,X,Z=island["rect"]
            if Z<b: x,z,X,Z=x+d,z+2*(a-b),X+d,Z+2*(a-b)
            mid=((x+X)/2,(z+Z)/2)
            self.assertTrue(blocked(mid,mid,.48))
            self.assertTrue(any(x==r[0] and z==r[2] and X==r[3] and Z==r[5]
                                for r in (world["solids"][j] for j in world["navBoxes"])))
        for zone in (plan["floorZones"][0],plan["floorZones"][-1]):
            x,z,X,Z=zone["rect"]
            if Z<b: x,z,X,Z=x+d,z+2*(a-b),X+d,Z+2*(a-b)
            role=plan["materials"][zone["material"]]
            area=sum((r[5]-r[2])*(r[7]-r[4]) for r in world["art"]
                     if r[0]==role and is_walk_surface(r)
                     and x-1e-6<=r[2]<r[5]<=X+1e-6 and z-1e-6<=r[4]<r[7]<=Z+1e-6)
            self.assertAlmostEqual(area,(X-x-.48)*(Z-z-.48),places=5)

    def test_floor_partition_covers_deck_exactly_except_actual_open_grates(self):
        floor=[(r[2],r[4],r[5],r[7]) for r in world["art"] if is_walk_surface(r)]
        # Turn the small local grate authoring rectangles into the same S space.
        bridge=plan["bridge"]["bounds"]
        grates=[*plan["grates"],[-.25,bridge[1]+.32,.37,bridge[3]-.32]]
        a,b=plan["switchbacks"]; _,c,d=plan["legCenters"]
        def transform(r):
            x,z,X,Z=r
            if (z+Z)*.5>a: return x,z,X,Z
            if (z+Z)*.5>b: return c-X,2*a-Z,c-x,2*a-z
            return d+x,z+2*(a-b),d+X,Z+2*(a-b)
        holes=[transform(r) for r in grates]
        # Check each atomic cross-section rather than comparing just the area
        # sum, so an overlapping face cannot compensate for a missing face.
        for L,F,R,N in world["deck"]:
            inside_band=lambda r: L<=r[0] and F<=r[1] and r[2]<=R and r[3]<=N
            panels=[r for r in floor if inside_band(r)]
            voids=[r for r in holes if inside_band(r)]
            cuts=sorted({F,N,*(v for r in panels+voids for v in (r[1],r[3]))})
            for z,Z in zip(cuts,cuts[1:]):
                t=(z+Z)*.5
                a=[(l,r) for l,f,r,n in panels if f<t<n]
                b=[(l,r) for l,f,r,n in voids if f<t<n]
                events=sorted({L,R,*(v for lr in a+b for v in lr)})
                for x,X in zip(events,events[1:]):
                    q=(x+X)*.5
                    self.assertEqual(sum(l<q<r for l,r in a),int(not any(l<q<r for l,r in b)),(q,t))

    def test_strips_hold_texel_aspect_and_switchbacks_turn_their_panel_axes(self):
        trims=[r for r in world["art"] if r[1]=="deckTrim"]
        aspects={cold_return.floor_key(k):w/h for k,(stem,(w,h)) in TRIMS.items()}
        for name,_,x,y,z,X,Y,Z,axis,tile,cross,width in trims:
            start,end=(z,Z) if axis==0 else (x,X)
            self.assertIn(axis,(0,1))
            self.assertGreater(width,0)
            self.assertAlmostEqual(tile,width*aspects[name])
            self.assertGreaterEqual(start+1e-6,cross)
            self.assertLessEqual(end-1e-6,cross+width)
            if name=="andromeda-trim/trench": self.assertTrue(-.06<=Y<=-.045)
            else: self.assertEqual(Y,0)
        for L,F,R,N in world["deck"][-2:]:
            turn_rows=[r for r in trims if L<=r[2]<r[5]<=R and F<=r[4]<r[7]<=N]
            along_x=[r for r in turn_rows if r[0] in ("andromeda-trim/edge","andromeda-trim/cargo")]
            across=[r for r in turn_rows if r[0]=="andromeda-trim/joint"]
            self.assertGreaterEqual(len(along_x),2)
            self.assertTrue(all(r[8]==0 for r in along_x))
            self.assertTrue(any(r[8]==1 for r in across))
        for x,z,*_ in world["route"]["gates"]:
            covers=[r for r in trims if r[2]<x<r[5] and r[4]<z<r[7]]
            self.assertEqual(len(covers),1)
            self.assertIn(covers[0][0],("andromeda-trim/sill","andromeda-trim/rust"))
            self.assertEqual(covers[0][8],0)

    def test_service_machines_light_both_turns_without_new_shadows(self):
        names={r["name"] for r in world["machines"]}
        self.assertIn("Main intake compressor pair",names)
        self.assertIn("Recovery bank cyan",names)
        self.assertIn("Recovery bank amber",names)
        self.assertGreaterEqual(sum("switchback power bank" in n for n in names),9)
        self.assertEqual(len(world["machines"]),len(names))
        for i,(L,F,R,N) in enumerate(world["deck"][-2:]):
            services=[e for e in world["emitters"] if L<e["at"][0]<R
                      and abs(e["at"][2]-(F if i==0 else N))<1.2]
            self.assertGreaterEqual(len(services),4)
            self.assertEqual({e["material"] for e in services},{"andromeda-lamp/blue","andromeda-lamp/amber"})
            self.assertTrue(all(e["normal"][2]*(1 if i==0 else -1)>.55 for e in services))
        self.assertEqual(len(world["shadowSpots"]),2)
        self.assertLessEqual(len(world["spots"]),48)
        self.assertEqual(len(world["liveOnly"]),len(set(world["liveOnly"])))
        self.assertTrue(all(0<=i<len(world["spots"]) for i in world["liveOnly"]))

    def test_art_envelope_signs_and_grate_voids(self):
        self.assertLess(len(world["art"]),2304)
        self.assertTrue(all(row[5]>row[3] and row[6]>0 for row in world["art"] if row[1]=="drum"))
        self.assertEqual(len(world["signs"]),4)
        for id_,_,_,_,width,h,yaw in world["signs"]:
            self.assertTrue((GAME/"environment/cold-return/signage"/(id_+".png")).is_file())
            self.assertLess(4,width/h)
            self.assertEqual(yaw,math.pi if id_=="core" else 0)
        # Original lock grate is on the first leg; the bridge grate is checked separately.
        for x,z,X,Z in plan["grates"][:2]:
            x=(x+X)/2
            deck=[row for row in world["art"] if is_walk_surface(row)]
            self.assertFalse(any(row[2]<x<row[5] and row[4]<(z+Z)/2<row[7] for row in deck))
            bars=[row for row in world["art"] if row[:2]==[plan["materials"]["grate"],"box"]
                  and row[2]<x<row[5] and z<row[4]<Z]
            self.assertLess(sum(row[7]-row[4] for row in bars),.4*(Z-z))
            self.assertGreater(len(bars),3)


if __name__=="__main__": unittest.main()
