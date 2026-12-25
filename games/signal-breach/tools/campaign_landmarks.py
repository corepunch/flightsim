"""Original freight-handling architecture, compiled as vertex-lit Q3 misc_model.
The portal is outside soldier reach; only the boom reaches over playable cells.
"""
def add_landmark(d,centers,deck,metres,box,drum,pipe):
    if d.scheme != 'freight':raise ValueError(d.scheme)
    cx,cz=centers['H']; X,Z=metres((cx,cz));rear=Z+7.6
    # Center of the full working hoist is aligned with the crew muster pad.
    # Place both posts in the actual south boundary wall, never in the movement graph.
    def beam(key,x,z,y,X,Z,Y,r):pipe(key,(x,y,z),(X,Y,Z),r)
    for s in (-1,1):
        col=X+s*4.85
        box('iron',col-.49,.02,rear-.53,col+.49,.36,rear+.54)
        box('ochre',col-.32,.36,rear-.36,col+.32,6.18,rear+.36)
        for h in (.60,2.25,4.35):box('stripe',col-.34,h,rear-.38,col+.34,h+.22,rear+.38)
        # Cantilever: two clearly separated rails and a zig-zag hydraulic truss.
        for h in (4.72,6.10):box('ochre',col-.19,h,Z-2.65,col+.19,h+.24,rear+.43)
        for j in range(5):
            z=Z-2.65+j*2
            beam('silver',col,z,4.84 if j%2==0 else 6.18,col,z+2,6.18 if j%2==0 else 4.84,.105)
        beam('iron',col,rear,5.95,col,rear+2.25,.25,.23)
    for z in (Z-2.40,Z+.76,rear):
        box('ochre',X-5.06,5.00,z-.19,X+5.06,5.39,z+.19)
        for x in (-3.15,-1.05,1.05,3.15):
            box('stripe',X+x-.25,4.95,z-.22,X+x+.25,5.05,z+.22)
    # Traveling trolley, winding drum, suspension and red swaged lifting block.
    box('iron',X-1,5.15,Z-2.57,X+1.32,5.81,Z-2.18)
    beam('steel',X-.72,Z-2.37,5.68,X+.64,Z-2.37,5.68,.28)
    for v in (-.38,.38):beam('black',X+v,Z-2.39,5.46,X+v,Z-2.39,3.36,.06)
    box('orange',X-.58,3.14,Z-2.65,X+.58,3.42,Z-2.13)
    beam('brass',X,Z-2.39,3.15,X+.04,Z-2.39,2.89,.09)
    beam('brass',X+.04,Z-2.39,2.89,X+.27,Z-2.39,2.98,.09)
