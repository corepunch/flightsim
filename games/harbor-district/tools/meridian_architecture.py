"""Grand Meridian architectural kit. Metres, +Z up; all renderable solids are Q3 brushes.

These built-ins stay in the shared offline light/visibility pass. There are no
standalone runtime props, new material roles, images, translucent layers or effects.
"""
import math


def _span(solids, role, x, depth, yz):
    """Extrude a convex elevation on the Y/Z plane, with physical texture coordinates."""
    a, b = x-depth/2, x+depth/2
    left = [[a,y,z,y,z] for y,z in yz]
    right = [[b,y,z,y,z] for y,z in yz]
    faces = [list(reversed(left)), right]
    for i, (y,z) in enumerate(yz):
        yy,zz = yz[(i+1) % len(yz)]
        length = math.hypot(yy-y,zz-z)
        faces.append([[a,y,z,0,0],[b,y,z,depth,0],
                      [b,yy,zz,depth,length],[a,yy,zz,0,length]])
    solids.append({'material':'meridian/'+role, 'detail':True, 'faces':faces})


def _arcade(box, solids, x, column_y):
    """Shallow stone arches supported by the real column line, not painted arches."""
    spring, crown, top = 4.38, 5.52, 5.99
    for y in column_y:
        box('pale-stone', x-.42,y-.42,spring-.13, x+.42,y+.42,spring+.06)
        box('ivory', x-.39,y-.40,spring-.23, x+.39,y+.40,spring-.13)
    for y0,y1 in zip(column_y,column_y[1:]):
        mid=(y0+y1)/2; half=(y1-y0)/2; rise=crown-spring
        # Exact circular segment; seven visible stones, central projecting keystone.
        radius=(half*half+rise*rise)/(2*rise)
        angle=math.asin(half/radius); center_z=crown-radius
        def p(t):
            return mid+radius*math.sin(t), center_z+radius*math.cos(t)
        for k in range(7):
            y,z=p(-angle+2*angle*k/7); yy,zz=p(-angle+2*angle*(k+1)/7)
            key=k==3
            # Adjacent wedge seams meet exactly. No duplicate/offset coplanar faces.
            band=.28
            lower=.13 if key else 0
            _span(solids, 'pale-stone' if not key else 'ivory', x,
                  .80 if key else .67, [(y,z-lower),(yy,zz-lower),(yy,zz+band),(y,z+band)])
            _span(solids,'ivory', x,.51,[(y,z+band),(yy,zz+band),(yy,top),(y,top)])
        box('pale-stone',x-.39,y0,top,x+.39,y1,6.10)


def _trim_ring(box, role, x0,y0,x1,y1, width, lo,hi):
    """Four coplanar mitre-free strips sharing edges, never four overlapping slabs."""
    box(role,x0,y0,lo,x1,y0+width,hi)
    box(role,x0,y1-width,lo,x1,y1,hi)
    box(role,x0,y0+width,lo,x0+width,y1-width,hi)
    box(role,x1-width,y0+width,lo,x1,y1-width,hi)


def build_joinery(box, solids, point):
    # From the vestibule the character sees through a progression: threshold,
    # central light well, side arcades and finally warm-lit rear portals.
    initial=len(solids)
    for x in (-7.15,7.15):
        _arcade(box,solids,x,(5.4,10.05,13.4))
    arches=len(solids)-initial
    # Deep trays above the existing paired chandeliers. The former perimeter
    # looked like a thin line in profile; a dropped outer fascia, shadow reveal
    # and raised plaster field now catch the existing four-bounce light.
    for y0,y1 in ((4.55,9.20),(9.70,14.22)):
        _trim_ring(box,'pale-stone',-3.10,y0,3.10,y1,.22,5.63,6.10)
        _trim_ring(box,'ivory',-2.88,y0+.22,2.88,y1-.22,.16,5.78,6.10)
        _trim_ring(box,'brass',-2.72,y0+.38,2.72,y1-.38,.05,5.89,6.10)
    # Concierge key press. Actual open pigeonholes, set behind the standing
    # side of the check-in counter. Depth and shadow close to a real cabinet;
    # the far wall is its base instead of one flat picture of a shelf.
    y0,y1=7.15,10.85
    # A former plaster wall bead starts at x=9.34: the visible backing must
    # stand proud of it across the entire cabinet. Keep the 23 cm divider
    # depth; warm leather makes the recesses legible at the public counter.
    box('book',9.30,y0,.16,9.52,y1,3.06)
    box('dark-walnut',9.02,y0,.12,9.45,y1,1.05)
    box('black-marble',8.95,y0-.09,1.05,9.51,y1+.09,1.17)
    for y in (y0, y1-.12):
        box('dark-walnut',9.03,y,1.17,9.50,y+.12,2.91)
    for i in range(1,6):
        y=y0+.12+i*(y1-y0-.24)/6
        box('dark-walnut',9.07,y-.032,1.17,9.30,y+.032,2.91)
    for z in (1.69,2.23,2.83):
        box('dark-walnut',9.05,y0+.12,z,9.30,y1-.12,z+.08)
    box('pale-stone',9.04,y0-.13,2.91,9.51,y1+.13,3.06)
    box('brass',9.10,y0-.07,3.06,9.51,y1+.07,3.13)
    # Paired rear-portal sconces sit on the side masonry, not the lettering
    # or the opening. The warm bounce creates a hierarchy at the end of the run.
    for x in (-7.90,7.90):
        box('brass',x-.12,14.40,2.14,x+.12,14.68,3.08)
        box('pale-stone',x-.24,14.29,2.25,x+.24,14.42,2.37)
        box('glow',x-.12,14.24,2.37,x+.12,14.40,2.93)
        box('brass',x-.20,14.24,2.93,x+.20,14.44,3.02)
        point(x,13.87,2.69,4.0,(1,.80,.62),68)
    # Residents facing the existing seating group now see a real reading-room
    # hearth. On the east wall, not blocked behind the sofas. No painted flame.
    y=22.3
    box('black-marble',-.77,y-.97,.08,-.61,y+.97,1.54)
    box('black-marble',-1.11,y-1.17,0,-.61,y+1.17,.12)
    for start in (y-1.15,y+.82):
        box('pale-stone',-.98,start,.12,-.68,start+.33,1.30)
        box('ivory',-1.02,start-.045,1.20,-.68,start+.375,1.32)
    box('pale-stone',-.99,y-1.16,1.32,-.64,y+1.16,1.56)
    box('dark-walnut',-1.08,y-1.28,1.56,-.63,y+1.28,1.70)
    for t in (y-.60,y+.60):
        box('brass',-.99,t-.05,.14,-.82,t+.05,.45)
    box('brass',-.98,y-.65,.30,-.90,y+.65,.38)
    # Above-head lounge cornice frames the hearth and leaves the certified
    # heading, headroom and furniture hulls intact.
    _trim_ring(box,'pale-stone',-9.58,18.22,-.62,25.58,.22,3.27,3.50)
    _trim_ring(box,'ivory',-9.36,18.44,-.84,25.36,.10,3.38,3.50)
    return {'sideArcadeBays':4,'arcadeBrushes':arches,'ceilingLightWells':2,
            'conciergeCubbyColumns':6,'conciergeCubbyRows':3,'loungeHearths':1,
            'newBrushes':len(solids)-initial}
