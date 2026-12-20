"""Shared atlas layout in pixels. Pattern coordinates start at the upper left."""

PAD = 3
SIZE = 512
PANELS = dict(
    face=(0,0,256,192), coatFront=(256,0,384,192), coatBack=(384,0,512,192),
    legFront=(0,192,144,512), legBack=(144,192,288,512), arm=(288,192,400,512),
    shoe=(400,192,464,320), skin=(464,192,512,320), hand=(400,320,512,432))


# The player shares one side across the centre line. Each long leg strip
# covers a single leg, with separate art for the front and back.
PLAYER_PANELS = dict(
    arm=(0,0,88,224), coatBack=(88,0,176,224), face=(352,0,512,224),
    hand=(176,0,352,176), skin=(176,176,352,224),
    coatFront=(0,224,192,512), legFront=(192,224,296,512),
    legBack=(296,224,400,512), shoe=(400,224,512,512))


def panels(appearance):
    return PLAYER_PANELS if appearance=="player" else PANELS


def packed(panel, u, v, appearance):
    x,y,X,Y = panels(appearance)[panel]
    return (x+PAD+(X-x-2*PAD)*u)/SIZE, 1-(y+PAD+(Y-y-2*PAD)*v)/SIZE
