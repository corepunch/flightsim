"""Shared atlas layout in pixels. Pattern coordinates start at the upper left."""

PAD = 3
SIZE = 512
PANELS = dict(
    face=(0,0,256,192), coatFront=(256,0,384,192), coatBack=(384,0,512,192),
    legFront=(0,192,144,512), legBack=(144,192,288,512), arm=(288,192,400,512),
    shoe=(400,192,464,320), skin=(464,192,512,320), hand=(400,320,512,432))


# The player reuses one side of the face and the zip front on both sides.
# The two leg panels leave room for distinct front and rear belt details.
PLAYER_PANELS = dict(
    arm=(0,0,86,256), coatBack=(86,0,256,256), face=(256,0,512,256),
    coatFront=(0,256,192,512), legFront=(192,256,270,512),
    legBack=(270,256,348,512), shoe=(348,256,444,512),
    skin=(444,256,512,444), hand=(444,444,512,512))


def panels(appearance):
    return PLAYER_PANELS if appearance=="player" else PANELS


def packed(panel, u, v, appearance):
    x,y,X,Y = panels(appearance)[panel]
    if appearance=="player" and panel=="face":
        # Register the old wrap's centre, pupil, temple and ear to the
        # hand-painted half portrait. Both sides meet at the nose.
        from numpy import interp
        u=interp(abs(u-.5)*250,[0,30,57,90,125],[1,.74,.50,.23,0])
        v=interp(v*186+3,[3,33,66,79,109,120,142,166,189],
                 [0,.12,.29,.385,.552,.61,.735,.94,1])
    return (x+PAD+(X-x-2*PAD)*u)/SIZE, 1-(y+PAD+(Y-y-2*PAD)*v)/SIZE
