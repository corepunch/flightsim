"""Corner rolls and inset glazing shared by the transit bodies."""
import math

from .box import edges, inset_loop
from .vectors import cross, dot, sub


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
