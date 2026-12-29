"""Original Helix infirmary furniture, visible Scener models and exact solids.

Leave every true BSP light lens, lamp, wall and portal in the parent recipe.
The visual equipment inherits the exact old collidable component volumes;
none of these invisible physical proxies emits or renders.
"""


def furnish_bed(w,z):
    # The original six treatment-plinth, platform, mattress, pillow and
    # end-restraint solids remain real Q3 SOLID clips. Their component union,
    # including low foot room and standing clearance, is unchanged.
    for lo,hi in (
        ((-25.5,0,z-.53),(-24.55,.60,z+.53)),
        ((-25.65,.60,z-.69),(-22.9,.78,z+.69)),
        ((-25.55,.78,z-.52),(-23.1,.94,z+.52)),
        ((-25.6,.94,z-.49),(-25.03,1.08,z+.49)),
        ((-25.525,.78,z-.7),(-25.375,1.12,z+.7)),
        ((-23.105,.78,z-.7),(-22.955,1.12,z+.7)),
    ):
        w.clip(lo,hi,'solidclip')
    w.place('ClinicalBed',(-24.275,0,z))
    # Original cabinet behind the genuine, separately baked +X lens.
    w.clip((-25.76,.95,z-.52),(-25.46,2.1,z+.52),'solidclip')
    w.place('ClinicalHeadwall',(-25.61,.95,z))
    w.props[-1]['mount']='clinical-headwall'


def furnish_prep(w):
    # Original cabinet, top and two pull volumes. Real old tray support y=.98.
    for lo,hi in (
        ((-20.9,0,13.50),(-18.78,.82,14.18)),
        ((-21.0,.82,13.43),(-18.68,.98,14.25)),
        ((-20.75,.1,14.17),(-20.55,.70,14.23)),
        ((-19.15,.1,14.17),(-18.95,.70,14.23)),
    ):
        w.clip(lo,hi,'solidclip')
    w.place('ClinicalPrepCabinet',(-19.84,0,13.84))
