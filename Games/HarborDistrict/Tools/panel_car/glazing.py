"""Fitted panes, painted surrounds and rubber seals."""
import math
from .mesh import strip
from .vectors import along, arc, bilinear, lerp


def recess_glass(mesh,outline,out,center):
    # The outer edge stays welded to the painted surround. The glass sits
    # just inboard of the black reveal so reflections stop at the seal.
    inner=[]
    for p in outline:
        x,y,z=lerp(p,center,.047)
        # Leave room for a bright sill strip above the inner rubber.
        y=lerp(p,center,.078)[1]
        if out[0]:
            x-=out[0]*.013
        else:
            # The wide windscreen needs a narrower fraction at its side posts.
            x=p[0]*.982
            z=mesh.style.station(mesh.style.longitudinal(z)-out[2]*.013)
        inner.append((x,y,z))
    return inner


def gasket(mesh,outline,out,center=None):
    if center is None:
        center=tuple(sum(values)/len(outline) for values in zip(*outline))
    inner=recess_glass(mesh,outline,out,center)
    seal(mesh,outline,inner,out,{})
    return inner


def seal(mesh,outline,inner,out,joints):
    # Walk back along the glass edge through any vent post junctions.
    for i,p in enumerate(outline):
        edge=[outline[i-1],p,inner[i],*joints.get(i,()),inner[i-1]]
        mesh.polygon("rubber",edge,out,recipe=[(.26,.5)]*2+[(.96,.5)]*(len(edge)-2))


def vent_post(style,foot,front,rear):
    """Leave a usable vent and a full-size sliding pane under upright headers."""
    start,end=[style.longitudinal(p[2]) for p in foot]
    header,stop=[style.longitudinal(p[2]) for p in (front[-1],rear[-1])]
    post=max(start+.18,header+.085)
    if post<start+.36*(end-start) and stop-post>.34:
        return post
    return None


def door_glass(mesh,s,bottom,peaks,header,steps):
    # The glass follows the door contour with a smaller inner bend. Pair
    # the samples so each painted corner stays the same width around it.
    out=(s,.25,0)
    poly=(bottom[0],bottom[-1],peaks[-1],peaks[0])
    foot=[bilinear(poly,u,.089) for u in (.05,.95)]
    head=[bilinear(poly,u,.911) for u in (.05,.95)]
    if mesh.style.body=="sedan" and mesh.panel in ("rearLeft","rearRight"):
        foot[-1]=rear_glass_foot(mesh.style,foot[0],foot[1],head[1])
    curves=[]
    for i,j in ((0,-1),(-1,0)):
        if header[i]==peaks[i]:
            curves.append([head[i]])
            continue
        run=.65*math.dist(header[i],peaks[i])
        start=along(head[i],foot[i],run)
        end=along(head[i],head[j],run)
        curves.append(arc(start,head[i],end,steps))
    inside=curves[0]+curves[1][::-1]
    frame_edge(mesh,bottom,*foot,out)
    for i in (0,-1):
        mesh.polygon(mesh.frame,(bottom[i],header[i],inside[i],foot[i]),out)
    strip(mesh,mesh.frame,header,inside,out)
    door_windows(mesh,foot,curves,out)


def door_windows(mesh,foot,curves,out):
    """Fit the vent post between two panes and terminate it in the seal."""
    front,rear=curves
    outline=foot+rear+front[::-1]
    center=bilinear((*foot,rear[-1],front[-1]),.5,.5)
    leading=mesh.panel==mesh.style.door(out[0],mesh.style.cuts[0])
    post=vent_post(mesh.style,foot,front,rear) if leading else None
    top=1+len(rear)
    if post is None:
        pane=outline if mesh.distant else gasket(mesh,outline,out,center)
        a,b=pane[top+1:][::-1],pane[2:top+1]
        # One diagonal spans the opening. The remaining triangles
        # connect the rounded corners to the straight header.
        mesh.polygon("window",[*pane[:2],b[0],a[0]],out)
        mesh.polygon("window",[a[0],b[0],b[-1],a[-1]],out)
        for corner in (a,b):
            mesh.polygon("window",corner,out)
        return
    inner=recess_glass(mesh,outline,out,center)
    # Locate the upright by distance from the hinge. Its two sides split
    # only the inside edges of the upper and lower rubber strips.
    def split(a,b):
        return [lerp(a,b,(mesh.style.station(post+d)-a[2])/(b[2]-a[2])) for d in (-.014,.014)]
    base=split(*inner[:2])
    head=split(inner[top+1],inner[top])
    seal(mesh,outline,inner,out,{1:base[::-1],top+1:head})
    mesh.polygon("rubber",[*base,*head[::-1]],out)
    for i,bend in enumerate((inner[top+1:][::-1],inner[2:top+1])):
        # Keep the fillet local, with one diagonal across each flat pane.
        mesh.polygon("window",[inner[i],base[i],head[i],bend[0]],out)
        mesh.polygon("window",[bend[0],head[i],bend[-1]],out)
        mesh.polygon("window",bend,out)


def frame_edge(mesh,edge,a,b,out):
    mid=len(edge)//2
    for k,(p,q) in enumerate(zip(edge,edge[1:])):
        mesh.polygon(mesh.frame,(p,q,a if k<mid else b),out)
    mesh.polygon(mesh.frame,(edge[mid],b,a),out)


def screen(mesh,bottom,top,out,posts):
    """Three broad facets follow the cowl and the bowed roof header."""
    poly=(bottom[0],bottom[-1],top[-1],top[0])
    def rail(t):
        ends=[bilinear(poly,u,t) for u in (.03,.97)]
        _,y,z=lerp(bottom[3],top[3],t)
        x=ends[1][0]*.32
        return [ends[0],(-x,y,z),(x,y,z),ends[1]]
    base,head=rail(.075),rail(.94)
    # Share the deck and header vertices, without extending their
    # intermediate samples all the way through the glass.
    for outer,inner in ((bottom,base),(top,head)):
        if outer is bottom and mesh.style.passenger and not mesh.distant and out[2]<0:
            # Join each high shoulder to the near corner of the glass.
            for edge,pane in ((outer,inner),(outer[::-1],inner[::-1])):
                mesh.polygon(mesh.frame,(pane[0],*edge[:3],pane[1]),out)
                mesh.polygon(mesh.frame,(edge[2],edge[3],pane[1]),out)
            mesh.polygon(mesh.frame,(outer[3],inner[1],inner[2]),out)
        else:
            strip(mesh,mesh.frame,outer,[inner[i] for i in (0,0,1,1,2,3,3)],out)
    for i,post in zip((0,-1),posts):
        frame_edge(mesh,(bottom[i],post,top[i]),base[i],head[i],out)
    if out[2]<0 and mesh.style.body!="van" and not mesh.distant:
        pane=gasket(mesh,base+head[::-1],out)
        base,head=pane[:4],pane[4:][::-1]
    strip(mesh,"window",base,head,out)


def rear_glass_foot(style,left,foot,head):
    # The outer post follows the backlight. Keep the inner edge nearly
    # upright, leaving a broad wedge of sheet metal at the beltline.
    # Work in finished metres even where the tail changes scale.
    z=min(style.longitudinal(foot[2]),style.longitudinal(head[2])+.045)
    return lerp(left,foot,(style.station(z)-left[2])/(foot[2]-left[2]))


def framed_glass(mesh,bottom,top,out,posts,solid=False):
    """The windshield and backlight share their outer posts with the doors."""
    poly=(bottom[0],bottom[-1],top[-1],top[0])
    if out[2]:
        screen(mesh,bottom,top,out,posts)
        return
    edges=(bottom,(poly[1],posts[1],poly[2]),top[::-1],(poly[3],posts[0],poly[0]))
    if mesh.style.cargo:
        # Roll into the roof and belt over a narrow perimeter. A fan
        # through the centre would pull both highlights across the sign.
        panel=[bilinear(poly,u,v) for u,v in ((.035,.065),(.94,.065),(.94,.93),(.035,.93))]
        lower,upper=[mesh.style.fit(lerp(a,b,.5)) for a,b in (panel[:2],panel[2:])]
        rake=(abs(lower[0])-abs(upper[0]))/(upper[1]-lower[1])
        for i,edge in enumerate(edges):
            mesh.surface_normals[mesh.position(panel[i])]=(out[0],rake,0)
            frame_edge(mesh,edge,panel[i],panel[(i+1)%4],out)
        mesh.polygon(mesh.frame,panel,out)
        return
    if solid:
        # The fixed rear pillar is one continuous sheet.
        edge=[*bottom,posts[1],*top[::-1],posts[0]]
        center=bilinear(poly,.5,.5)
        for a,b in zip(edge,edge[1:]+edge[:1]):
            mesh.polygon(mesh.frame,(center,a,b),out)
        return
    margin=.09 if mesh.style.body=="van" else .15
    def trailing(u):
        left,right=lerp(poly[0],poly[3],u),lerp(poly[1],poly[2],u)
        # Keep a viable quarter light on short coupes with a raked roof.
        rear=mesh.style.longitudinal(right[2])
        edge=mesh.style.station(rear-mesh.style.rear_pillar)
        return max(.60,(edge-left[2])/(right[2]-left[2]))
    inside=[bilinear(poly,a,b) for a,b in ((.055,margin),(trailing(margin),margin),
                                           (trailing(1-margin),1-margin),(.055,1-margin))]
    inside[1]=rear_glass_foot(mesh.style,inside[0],inside[1],inside[2])
    for i,edge in enumerate(edges):
        frame_edge(mesh,edge,inside[i],inside[(i+1)%4],out)
    if not mesh.distant:
        inside=gasket(mesh,inside,out)
    mesh.polygon("window",inside,out)
