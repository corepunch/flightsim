"""Small deterministic visual-only industrial backdrop recipe.

Only dominant industrial districts adjacent to the finite survey qualify.
Rows are clipped to 100m edge cells; the renderer will still require actual
dry terrain under the entire projected frontage. No roads, collision,
buildings, radar, NPCs or routing records are added to the playable map.
"""
import math
import random


def industrial_horizon(plan, frame):
    if not plan.get("urbanDesign", {}).get("industrialHorizon"):
        return None
    x0,z0,x1,z1 = frame.bounds
    spans = [[] for _ in range(4)]
    for district in plan.get("autoDistricts", {}).values():
        mix=district.get("mix",{})
        if not mix or mix.get("industrial",0) < .75*sum(mix.values()):
            continue
        a,b,c,d=district["bounds"]
        for side, gap, lo, hi in ((0,a-x0,b,d),(1,x1-c,b,d),
                                  (2,b-z0,a,c),(3,z1-d,a,c)):
            if gap <= 35:
                spans[side].append((lo,hi))
    regions=[]; warehouses=[]
    for side, ranges in enumerate(spans):
        low,high=(z0,z1) if side<2 else (x0,x1)
        merged=[]
        for a,b in sorted(ranges):
            a=max(a,low);b=min(b,high)
            if a>=b: continue
            if merged and a<=merged[-1][1]+8: merged[-1]=(merged[-1][0],max(b,merged[-1][1]))
            else: merged.append((a,b))
        for a,b in merged:
            regions.append([side,a,b])
        for tile in range(int((high-low)/100)):
            # Exclude corner overlaps between perpendicular additions.
            if tile in (0,int((high-low)/100)-1): continue
            at=low+100*tile
            rng=random.Random((int(plan["seed"])*73856093+side*19349663+tile*83492791)&0xffffffff)
            for row in range(2):
                center=at+(50 if row==0 else (32 if tile%2 else 68))+rng.uniform(-4,4)
                width=rng.uniform(45,62) if row==0 else rng.uniform(27,45)
                depth=rng.uniform(24,34) if row==0 else rng.uniform(18,28)
                if center-width/2<at+4 or center+width/2>at+96:continue
                if not any(a<=center-width/2 and center+width/2<=b for a,b in merged):continue
                warehouses.append([side,center,width,depth,22+rng.uniform(0,12) if not row else 82+rng.uniform(0,16),
                                   rng.uniform(8.5,12.5) if not row else rng.uniform(13,19),
                                   rng.uniform(2.2,4.6),rng.randrange(4)])
    return {"regions":regions,"warehouses":warehouses} if warehouses else None


def woodland_horizon(plan, frame, cover):
    """Visual-only broadleaf clusters beyond measured residential dry frontage.

    Each candidate is local to one 100 m edge cell. The native renderer still
    resolves its full dry support and actual extended terrain surface.
    """
    if not plan.get("urbanDesign", {}).get("woodlandHorizon"):
        return None
    import shapely as geo
    x0,z0,x1,z1=frame.bounds
    spans=[[] for _ in range(4)]
    for district in plan.get("autoDistricts",{}).values():
        mix=district.get("mix",{})
        homes=sum(mix.get(k,0) for k in ("villa","bungalow","cottage","shack"))
        if not homes or homes<.75*sum(mix.values()):continue
        a,b,c,d=district["bounds"]
        for side,gap,lo,hi in ((0,a-x0,b,d),(1,x1-c,b,d),(2,b-z0,a,c),(3,z1-d,a,c)):
            if gap<=35:spans[side].append((lo,hi))
    industrial=industrial_horizon(plan,frame) or {}
    # Leave beach and ocean views completely alone, even for residential
    # districts near the coast. Exclude a 35m belt measured from actual
    # sand/water outlines, not a fictional global sea direction.
    coastal=geo.union_all([shape for shape,kind in cover if kind in ("water","sand")]).buffer(35)
    regions=[];trees=[]
    for side,ranges in enumerate(spans):
        low,high=(z0,z1) if side<2 else (x0,x1)
        fixed=(x0,x1,z0,z1)[side]
        def point(a):return (fixed,a) if side<2 else (a,fixed)
        merged=[]
        for a,b in sorted(ranges):
            a=max(a,low+100);b=min(b,high-100)
            if a>=b:continue
            if merged and a<=merged[-1][1]+8:merged[-1]=(merged[-1][0],max(b,merged[-1][1]))
            else:merged.append((a,b))
        safe=[]
        for a,b in merged:
            edge=geo.LineString([point(a),point(b)]).difference(coastal)
            for s,l,h in industrial.get("regions",[]):
                if s==side:edge=edge.difference(geo.LineString([point(l-35),point(h+35)]))
            for part in geo.get_parts(edge):
                if part.geom_type!="LineString" or part.length<110:continue
                lo,hi=(part.bounds[1],part.bounds[3]) if side<2 else (part.bounds[0],part.bounds[2])
                safe.append((lo,hi));regions.append([side,lo,hi])
        for tile in range(1,int((high-low)/100)-1):
            at=low+100*tile
            rng=random.Random((int(plan["seed"])*83492791+side*73856093+tile*19349663)&0xffffffff)
            # Uneven woodland edge and gaps; no continuous straight row.
            left=rng.uniform(17,35);right=rng.uniform(64,84)
            if rng.randrange(2):left,right=right,left
            clusters=((left,36,3),(right,85,2),((left+right)/2,172,3))
            added=[]
            for c,d,n in clusters:
                for _ in range(n):
                    for trial in range(16):
                        along=at+c+rng.uniform(-15,15);distance=d+rng.uniform(-12,22)
                        scale=rng.uniform(.95,1.58);variant=rng.randrange(3)
                        if not at+6<=along<=at+94 or distance<28:continue
                        if not any(a+16<=along<=b-16 for a,b in safe):continue
                        if any(math.hypot(along-p,distance-q)<9 for p,q in added):continue
                        added.append((along,distance))
                        trees.append([side,round(along,3),round(distance,3),round(scale,3),variant,
                                      round(rng.uniform(-math.pi,math.pi),4)])
                        break
    if len(regions)>16 or len(trees)>256:
        raise ValueError("Woodland horizon exceeds 256 far-tree envelope")
    return {"regions":regions,"trees":trees} if trees else None
