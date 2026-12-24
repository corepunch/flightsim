"""Original vehicle ergonomic attachment data, derived from actual fitted geometry."""
import math
from .box import belt_lift
from .layout import UPPER_SCALE
from .interior import front_profile,front_cushion,floor_height
from .box_detail import door_pull_center


def panel_points(parts,name,material):
    part=next(p for p in parts if p["material"]==material and any(s["name"]==name for s in p.get("panels",())))
    p=part["positions"]
    return [tuple(p[3*i:3*i+3]) for s in part["panels"] if s["name"]==name
            for i in part["indices"][s["start"]:s["end"]]]


def surface_x(points,y,z):
    # Barycentric projection on the actual Y/Z body face, not a guessed
    # shell half width. Chrome relief protrudes 14mm past this surface.
    hits=[]
    for a,b,c in zip(points[::3],points[1::3],points[2::3]):
        u=[bb-aa for aa,bb in zip(a,b)];v=[cc-aa for aa,cc in zip(a,c)]
        determinant=u[1]*v[2]-u[2]*v[1]
        if abs(determinant)<1e-8:continue
        s=((y-a[1])*v[2]-(z-a[2])*v[1])/determinant
        t=(u[1]*(z-a[2])-u[2]*(y-a[1]))/determinant
        if s>=-1e-5 and t>=-1e-5 and s+t<=1+1e-5:
            hits.append(a[0]+s*u[0]+t*v[0])
    if not hits:raise ValueError("Door pull center does not project onto its actual shell")
    return min(hits)


def quantile(values,fraction):
    values=sorted(values);i=(len(values)-1)*fraction;k=math.floor(i)
    return values[k]*(1-(i-k))+values[min(k+1,len(values)-1)]*(i-k)


def layout(style,paint,parts,hinges,seat):
    z,y=door_pull_center(paint,"frontDoor")
    outer=(surface_x(panel_points(parts,"frontLeft","body"),y,z)-.014,y,z)
    card=panel_points(parts,"frontLeft","interior")
    # The upper liner edge is a continuous pull surface. The grip starts
    # near the hinge while open, travels to a natural mid-liner hold closed.
    cx=max(x for x,_,_ in card)+.018;cy=max(y for _,y,_ in card)-.035
    zs=[z for _,_,z in card]
    inner=(cx,cy,min(zs)+.36*(max(zs)-min(zs)))
    closed=(cx,cy,quantile(zs,.54))
    hinge=next(h for h in hinges if h["name"]=="frontLeft")
    profile=front_profile(style)
    entry=("raised-short" if profile=="short" else "raised") if style.body=="jeep" else profile
    wheel=style.fit((-.408,.981+belt_lift(style)/UPPER_SCALE,-.381+style.cab_shift))
    return dict(seatXZ=[round(seat[i],5) for i in (0,2)],
                cushion=round(front_cushion(style),5),floor=round(floor_height(style),5),
                wheel=[round(v,5) for v in wheel],wheelRadiusX=round(.16*style.width/1.868,5),
                outer=[round(v,5) for v in outer],
                innerOpen=[round(v,5) for v in inner],
                innerClosed=[round(v,5) for v in closed],
                hinge=[round(v,5) for v in hinge["pivot"]],angle=hinge["radians"],
                seatProfile=profile,entryProfile=entry)
