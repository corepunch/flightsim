"""Station-local night shift. Values are baked into the static BSP; not camera settings.

Point/spot units follow q3map2. Fixtures keep their actual masked visible
emission: lowering room fill must not turn a productive work lamp off.
"""
# Ship cargo is the darkest underway; identified stations keep their own visual
# function (warmer refuge at Freeport, cold instruments at Sluice).
# env, minlight, indirect output, omnidirectional fill scale, spot scale.
LOOKS = {
    'ship':     (4.0, 3.0, .74, .10, .31),
    'drift':    (5.0, 3.0, .78, .13, .39),
    'sluice':   (4.0, 3.0, .74, .10, .29),
    'cinder':   (4.0, 3.0, .73, .10, .25),
    'freeport': (6.0, 4.0, .80, .13, .35),
}
WORK='andromeda-lamp/work'
GOLD='andromeda-lamp/guide-amber'
BLUE='andromeda-lamp/guide-blue'

def baked(w):
    if w.name == 'helix':
        m=w.mood
        return dict(ambient=m['ambient'],minlight=m.get('minlight',max(12,m['ambient']-6)),
                    brightness=m.get('brightness',1.15),lights=w.lights,spotlights=w.spotlights,surface_lights=m['surface'])
    ambient,low,brightness,point,spot=LOOKS[w.name]
    # Distant identifiers and signal lamps need very little power; broad roof
    # lenses still light a real work pool, but must not wash out the whole hall.
    strengths=dict(w.mood['surface'])
    for role,base in list(strengths.items()):
        factor = {WORK:.56, GOLD:.47, BLUE:.21, 'lights/strip-magenta':.16,
                  'lights/strip-cyan':.29,'lights/strip-amber':.38}.get(role,.54)
        strengths[role]=round(base*factor)
    return dict(ambient=ambient,minlight=low,brightness=brightness,
                lights=[[*row[:-1],round(row[-1]*point,3)] for row in w.lights],
                spotlights=[dict(row,strength=round(row['strength']*spot,3),
                                  cone=min(row['cone'],52.0)) for row in w.spotlights],
                surface_lights=strengths)

def doorway(w,cx,z,y,half,height):
    # Mark personnel portals, never ship apertures. These are inlaid in the
    # outer face of the existing jamb/top; they do not shrink its clear width.
    # Actual emitting area is small. A dark collar and separate warning bar
    # give the lit strip a physical edge, not a floating UI line.
    role='andromeda-lamp/amber'
    w.mood['surface'].setdefault(role,6500)
    for sign in (-1,1):
        x=cx+sign*(half+.12)
        w.box('industrial/oxide',(x-.15,y+.18,z-.27),(x+.15,y+height-.09,z+.03))
        w.box(role,(x-.054,y+.29,z-.31),(x+.054,y+height-.19,z-.245))
    w.box('industrial/oxide',(cx-half-.24,y+height+.03,z-.27),(cx+half+.24,y+height+.33,z+.03))
    w.box(role,(cx-half-.15,y+height+.115,z-.31),(cx+half+.15,y+height+.21,z-.245))
