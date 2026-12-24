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
