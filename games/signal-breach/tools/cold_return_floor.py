"""Compose flush floor modules with fixed-aspect strips and real shallow channels."""

from dataclasses import dataclass
import math


# Dimensions of the allowlisted source strips. The importer verifies each.
TRIMS = {
    "edgeTrim": ("r_trim_22c", (256,64)),
    "sillTrim": ("r_trim_22d", (256,64)),
    "rustTrim": ("r_trim_22f", (256,64)),
    "jointTrim": ("u_trm16_1", (256,32)),
    "trenchTrim": ("ubase_trim44", (256,64)),
    "cargoTrim": ("r_trim_22j", (256,64)),
}


def intersection(a,b):
    x,z=max(a[0],b[0]),max(a[1],b[1])
    X,Z=min(a[2],b[2]),min(a[3],b[3])
    return (x,z,X,Z) if x<X-1e-7 and z<Z-1e-7 else None


def subtract(outer,inside):
    x,z,X,Z=outer; a,b,A,B=inside
    return (r for r in ((x,z,a,Z),(A,z,X,Z),(a,z,A,b),(a,B,A,Z))
            if r[2]>r[0]+1e-7 and r[3]>r[1]+1e-7)


@dataclass(frozen=True)
class Strip:
    role: str
    bounds: tuple
    axis: int
    height: float = 0

    @property
    def profile(self):
        x,z,X,Z=self.bounds
        cross,width=(z,Z-z) if self.axis==0 else (x,X-x)
        w,h=TRIMS[self.role][1]
        return self.axis,width*w/h,cross,width


def tile_rect(rect,normal,features,ground,trim):
    """Emit disjoint panels. A clipped strip keeps its uncut chart phase/aspect."""
    open_faces=[rect]
    for feature in features:
        remaining=[]
        for candidate in open_faces:
            cut=intersection(candidate,feature.bounds)
            if cut is None: remaining.append(candidate); continue
            trim(feature.role,cut,-.28,feature.height,feature.profile)
            remaining.extend(subtract(candidate,cut))
        open_faces=remaining
    for part in open_faces: ground(normal,part,-.28,0)


def zone_rim(bounds):
    """Frame a functional patch, without letting the hall's seams cross it."""
    x,z,X,Z=bounds
    w=.24
    return (Strip("sillTrim",(x,z,X,z+w),0),
            Strip("sillTrim",(x,Z-w,X,Z),0),
            Strip("edgeTrim",(x,z+w,x+w,Z-w),1),
            Strip("edgeTrim",(X-w,z+w,X,Z-w),1))


def pressure_features(bounds, door, lanes):
    """Frame the door and service crossing with separate flush wear plates."""
    _, far, _, near = bounds
    a, b, gate = door
    if not far < gate < near:
        return []
    # Two bright rail beds mark the pockets, with a quiet steel sill
    # between them. The side crossings use darker cargo grating.
    strips = [Strip("sillTrim", (a, gate - .24, b, gate + .24), 0)]
    strips.extend(Strip("cargoTrim", (c, gate - .28, d - .19, gate + .28), 0)
                  for c, d in lanes)
    for start, end in ((a, a + .17), (b - .17, b)):
        strips.extend(Strip("rustTrim", (start, lo, end, hi), 1)
                      for lo, hi in ((gate - 1.15, gate - .29), (gate + .29, gate + 1.15)))
    return strips


def hall_features(band,doors,ribs,wells,bridge=False):
    L,F,R,N=band
    width=R-L
    edge=.46 if width<=8 else .55
    result=[]
    # Door thresholds are two rail lines around a wide central plate, not
    # a stripe over the neighboring material. Rust indicates service access.
    for a,z,b,accent in doors:
        result.extend((Strip("jointTrim",(a,z-.36,b,z-.23),0),
                       Strip("rustTrim" if accent else "sillTrim",(a,z-.23,b,z+.24),0),
                       Strip("jointTrim",(a,z+.24,b,z+.37),0)))
    # Unfilled actual floor cut-outs keep separate narrow steel collars.
    for a,z,b,Z in wells:
        result.extend((Strip("edgeTrim",(a-.20,z,a,Z),1),
                       Strip("edgeTrim",(b,z,b+.20,Z),1),
                       Strip("sillTrim",(a-.19,z-.24,b+.19,z),0),
                       Strip("sillTrim",(a-.19,Z,b+.19,Z+.24),0)))
    result.extend((Strip("edgeTrim",(L,F,L+edge,N),1),
                   Strip("edgeTrim",(R-edge,F,R,N),1)))
    # Relieved, perforated cable gutters along one side of each broad bay,
    # and both sides of narrower decks. They remain solid for locomotion.
    if not bridge:
        sides=[L+edge] if width>10 else [L+edge,R-edge-.255]
        for x in sides:
            result.extend((Strip("trenchTrim",(x,F,x+.255,N),1,-.052),
                           Strip("jointTrim",(x+.255,F,x+.34,N),1)))
    if width>10:
        center=(L+R)*.5
        for sign in (-1,1):
            x=center+sign*min(3.2,width*.19)
            result.append(Strip("cargoTrim",(x-.13,F,x+.13,N),1))
    # Cross gaskets meeting the actual structural portal rhythm. In broad
    # halls the detail rhythm uses the same pitch as the wall buttresses.
    door_z=[z for _,z,_,_ in doors]
    seams=[z for z in ribs if F+.50<z<N-.50]
    for z in range(math.ceil(F+1),math.floor(N)-1,4):
        if not any(abs(z-r)<1.70 for r in seams): seams.append(z)
    for z in sorted(seams):
        if not any(abs(z-d)<.61 for d in door_z):
            result.append(Strip("jointTrim",(L+edge,z-.071,R-edge,z+.071),0))
    if bridge:
        # Distinct plated transitions into the real bridge, without filling
        # its cut-open grate stripe or increasing deck height.
        for z,Z in ((F,F+.42),(N-.42,N)):
            result.insert(0,Strip("sillTrim",(L+edge,z,R-edge,Z),0))
    return result


def turn_features(bounds,lips):
    L,F,R,N=bounds
    features=[]
    for a,z,X,Z in lips:
        axis=0
        features.extend((Strip("jointTrim",(a,z,X,z+.10),axis),
                         Strip("sillTrim",(a,z+.10,X,Z-.10),axis),
                         Strip("jointTrim",(a,Z-.10,X,Z),axis)))
    features.extend((Strip("edgeTrim",(L,F,R,F+.54),0),
                     Strip("edgeTrim",(L,N-.54,R,N),0),
                     Strip("trenchTrim",(L,F+.54,R,F+.82),0,-.055),
                     Strip("cargoTrim",(L,(F+N)/2-.18,R,(F+N)/2+.18),0)))
    for x in range(math.ceil(L+1),math.floor(R)-1,4):
        features.append(Strip("jointTrim",(x-.071,F+.82,x+.071,N-.54),1))
    return features
