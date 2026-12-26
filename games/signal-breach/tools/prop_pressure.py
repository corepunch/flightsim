"""Pressure Lock shells and fitted paint. Local +Z faces the operator."""
from pathlib import Path

from PIL import Image

ATLAS_SIZE = 512
PAD = 3
# Source rectangles in the 1024-square guide, followed by packed pixel bounds.
# The shared equipment finishes occupy the upper-left 256-square.
PANELS = {
    "stores":   ((0, 0, 512, 512),       (0, 256, 128, 416)),
    "breakers": ((512, 0, 1024, 512),    (128, 256, 256, 416)),
    "fan":      ((0, 512, 512, 1024),    (256, 0, 512, 256)),
    "tools":    ((512, 512, 1024, 720),  (256, 256, 512, 400)),
    "drawers":  ((512, 720, 1024, 872),  (256, 400, 512, 512)),
    "rackLid":  ((512, 872, 1024, 1024), (0, 416, 256, 512)),
}


def pack_panels(sheet):
    with Image.open(Path(__file__).resolve().parents[1]/"art/PressurePaint.png") as source:
        if source.width != source.height:
            raise ValueError("Pressure paint must match the square UV guide")
        for rect, (x, y, X, Y) in PANELS.values():
            bounds = tuple(round(v*source.width/1024) for v in rect)
            tile = source.crop(bounds).resize((X-x-2*PAD, Y-y-2*PAD), Image.Resampling.LANCZOS)
            # Extend edge texels through the gutter before mip filtering.
            w, h = tile.size
            sheet.paste(tile, (x+PAD, y+PAD))
            for col, dest in ((0, x), (w-1, X-PAD)):
                sheet.paste(tile.crop((col,0,col+1,h)).resize((PAD,h)), (dest,y+PAD))
            for row, dest in ((y+PAD, y), (Y-PAD-1, Y-PAD)):
                sheet.paste(sheet.crop((x,row,X,row+1)).resize((X-x,PAD)), (x,dest))


def panel_box(m, name, paint, center, size, bevel, *, front=None, top=None):
    m.box(name, paint, center, size, bevel)
    # A box loft produces a belt followed by bottom and top caps. Its first
    # edge faces +Z. Unwrap in local space before the placement quarter-turn.
    belt, _, lid = m.charts[-3:]
    if front:
        points, weights, _ = belt.faces.pop(0)
        m.chart(name+" front", front).faces.append((points, weights, [(x,-y) for x,y,z in points]))
    if top:
        points, weights, _ = lid.faces[0]
        lid.surface = top
        lid.faces[0] = points, weights, [(x,z) for x,y,z in points]


def toolBench(m):
    m.box("Kick plate", "rubber", (0,.06,0), (1.51,.12,.77), .17)
    panel_box(m, "Pedestal", "petrol", (0,.36,0), (1.46,.50,.76), .09, front="drawers")
    panel_box(m, "Worktop", "ivory", (0,.67,0), (1.68,.14,.96), .10, top="tools")
    m.box("Back rail", "petrol", (0,.81,-.43), (1.48,.16,.10), .14)
    m.box("Task light", "cyan", (0,.848,-.373), (.75,.037,.018))


def supplyRack(m):
    m.box("Footing", "iron", (0,.08,0), (1.86,.16,.79), .12)
    panel_box(m, "Stores", "ivory", (0,1.055,0), (1.81,1.81,.78), .047, front="stores")
    panel_box(m, "Canopy", "petrol", (0,2.035,0), (1.882,.17,.8315), .12, top="rackLid")


def powerCabinet(m):
    m.box("Plinth", "iron", (0,.105,0), (2.18,.21,2.53), .13)
    panel_box(m, "Switchgear", "vent", (0,1.111,0), (2.07,1.822,2.59), .07, front="breakers")
    panel_box(m, "Cowl", "steel", (0,2.105,0), (2.18,.19,2.71), .10, top="fan")
