"""Fit WALK fixtures outside both pedestrian streams without moving existing routes."""
import numpy as np
import shapely as geo

BODY=.24
POST_HALF=.06
SIDE=.68


def walk_profiles(graph,supports):
    """Exact centerline fallback and each permitted directed side strip, including its endpoint merges."""
    nodes=np.asarray(graph['nodes'],float)
    edges=np.asarray([tuple(row) if len(row)==4 else (*row,0) for row in graph['edges']],dtype=int)
    if not len(edges):return geo.STRtree([])
    edges=edges[edges[:,2]<0]
    legs=nodes[edges[:,:2]]
    # Only ordinary segments within reach of a support can affect this fit.
    original=geo.STRtree(geo.linestrings(legs))
    ids=np.unique(original.query(supports,predicate='dwithin',distance=9)[1])
    curves=list(original.geometries[ids]);legs=legs[ids];flags=edges[ids,3]
    for sign,bit in ((1,1),(-1,2)):
        use=(flags&bit)!=0
        a,b=legs[use,0],legs[use,1];d=b-a
        offset=sign*SIDE*np.stack([-d[:,1],d[:,0]],axis=1)/np.maximum(np.linalg.norm(d,axis=1),.001)[:,None]
        curves.extend(geo.linestrings(np.stack([a,a+offset,b+offset,b],axis=1)))
    return geo.STRtree(curves)


def fit_walk_supports(square,walks,obstacles,controls,graph):
    """Refit only already-authored WALK heads, on their original sidewalk.
    Route graph, signal stage, corresponding stop and facing never change.
    A physical support must not steal a previously traversable footway strip.
    """
    ped=[h for c in controls for h in c['heads'] if h['stage']==-1]
    if not ped:return
    # The walk geometry is already final here. A recomputed approximating
    # centerline cannot see sector joins and the side strips in the real graph.
    support=geo.points([h['point'] for h in ped]);ordinary=walk_profiles(graph,support)
    signed=geo.STRtree([geo.LineString(walks[w][:len(walks[w])//2+1])
                        for w in sorted({w for c in controls for w in c['walks']})])
    fixtures=geo.STRtree(obstacles+[geo.LineString(loop) for loop in walks])
    inside=square.walk.buffer(-.28);geo.prepare(inside)
    heads=[h for c in controls for h in c['heads']];positions=np.array([h['point'] for h in heads])
    slots={id(h):i for i,h in enumerate(heads)}
    # Half of the original 0.35m socket pitch; stable ordering favours
    # a shallow sideways correction, before moving away from its bank.
    offsets=sorted(((i,j) for i in range(-24,25) for j in range(-24,25) if 0<i*i+j*j<=24**2),
                   key=lambda a:(a[0]*a[0]+a[1]*a[1],abs(a[1]),a[0],a[1]))
    offsets=np.asarray(offsets,float)*.175
    for h,p in zip(ped,support):
        origin=np.asarray(h['point']);ix=slots[id(h)];facing=np.asarray(h['travel']);side=np.array([-facing[1],facing[0]])
        # Native signal posts are unrotated, six centimetres from center to face.
        original_post=geo.box(*(origin-POST_HALF),*(origin+POST_HALF))
        if not len(signed.query(original_post,predicate='dwithin',distance=SIDE+BODY+.02)):continue
        old=set(ordinary.query(original_post,predicate='dwithin',distance=BODY-1e-6))
        other=np.delete(positions,ix,axis=0)
        options=origin+offsets[:,0,None]*side+offsets[:,1,None]*facing
        pts=geo.points(options)
        eligible=geo.contains(inside,pts)
        # Keep small horizontal adjustments on the same curb bank. A line
        # through private ground or across a projecting traffic island is not permitted.
        best=None;score=None
        for row in np.flatnonzero(eligible):
            q=options[row];point=pts[row];distance=float(np.linalg.norm(q-origin))
            if score is not None and score[0]==0 and distance>score[1]+1e-6:break
            if len(other) and np.min(np.sum((other-q)**2,axis=1))<.8**2:continue
            if len(fixtures.query(point,predicate='dwithin',distance=.55)):continue
            if not geo.covers(inside,geo.LineString([origin,q])):continue
            if square.road.distance(point)<.29:continue
            post=geo.box(*(q-POST_HALF),*(q+POST_HALF))
            if len(signed.query(post,predicate='dwithin',distance=SIDE+BODY+.022)):continue
            touched=set(ordinary.query(post,predicate='dwithin',distance=BODY+.002))
            if not touched.issubset(old):continue
            choice=(len(touched),distance)
            if score is None or choice<score:score=choice;best=q
            if not touched:break
        if best is None:raise ValueError(f'No clear curb support for signed crossing near {h["point"]}')
        h['point']=best.tolist();positions[ix]=best
