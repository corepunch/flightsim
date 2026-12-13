"""Shared atlas layout in pixels. Pattern coordinates start at the upper left."""

PAD = 3
SIZE = 512
PANELS = dict(
    face=(0,0,256,192), coatFront=(256,0,384,192), coatBack=(384,0,512,192),
    legFront=(0,192,144,512), legBack=(144,192,288,512), arm=(288,192,400,512),
    shoe=(400,192,464,320), skin=(464,192,512,320), hand=(400,320,512,432))


def packed(panel, u, v):
    x,y,X,Y = PANELS[panel]
    return (x+PAD+(X-x-2*PAD)*u)/SIZE, 1-(y+PAD+(Y-y-2*PAD)*v)/SIZE
