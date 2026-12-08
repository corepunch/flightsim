#!/usr/bin/env python3
"""Model, unwrap and package Signal Breach's original skinned Titan."""
import argparse
from pathlib import Path

from enemy_mesh import (
    UP, EnemyMesh, Island, Layout, add, bake_atlas, cross, end_names,
    loft, package_model, packed_layout, paint_guide, rigid, section, sub,
    split_charts, transform, unit,
)

BODY = (0, .86, 0)

# Origins of the side, base, and end charts in TitanPaint.png, in 256-pixel
# atlas coordinates at 40 texels per unit. The paint coordinates stay fixed
# when parts are added to or removed from the runtime packing.
PAINT_ORIGINS = {
    "Carapace": ((4, 131), (4, 4), (44, 4)),
    "Sensor cowling": ((82, 159), (161, 159), (112, 203)),
    "Left cheek": ((4, 159), (84, 203), (117, 235)),
    "Right cheek": ((43, 159), (98, 203), (129, 235)),
    "FL Thigh": ((53, 60), (188, 203), (102, 221)),
    "FL Piston": ((4, 102), (242, 221), (77, 235)),
    "FL Knee": ((142, 184), (244, 203), (4, 221)),
    "FL Shin": ((75, 4), (136, 203), (37, 235)),
    "RR Thigh": ((99, 60), (202, 203), (114, 221)),
    "RR Piston": ((28, 102), (4, 235), (87, 235)),
    "RR Knee": ((182, 184), (18, 221), (32, 221)),
    "RR Shin": ((124, 4), (149, 203), (47, 235)),
    "FR Thigh": ((145, 60), (216, 203), (126, 221)),
    "FR Piston": ((52, 102), (15, 235), (97, 235)),
    "FR Knee": ((4, 203), (46, 221), (60, 221)),
    "FR Shin": ((173, 4), (162, 203), (57, 235)),
    "RL Thigh": ((191, 60), (230, 203), (138, 221)),
    "RL Piston": ((76, 102), (26, 235), (107, 235)),
    "RL Knee": ((44, 203), (74, 221), (88, 221)),
    "RL Shin": ((4, 60), (175, 203), (67, 235)),
}

def model_titan():
    model = EnemyMesh("Titan", "Chassis", BODY)
    fixed = rigid(0)
    # A thin swept chassis under a wide shell. The top cap becomes the dorsal paint island.
    horizontal = transform(BODY, (1, 0, 0), (0, 0, -1), UP)
    hull = [
        section(.42, .62, -.20, .50, .08),
        section(.58, .77, .035, .48, .07),
        section(.46, .71, .24, .38, .12),
        section(.31, .54, .33, .42, .15),
    ]
    loft(model, "Carapace", hull, horizontal, [fixed] * 4, "flank", ("vents", "armor"))

    front = transform(add(BODY, (0, -.10, 0)), (1, 0, 0), UP, (0, 0, 1))
    nose = [section(.32, .16, .40), section(.31, .17, .57),
            section(.22, .105, .76, .50, -.015)]
    loft(model, "Sensor cowling", nose, front, [fixed] * 3, "plate", ("rubber", "visor"))

    for side, name in ((-1, "Left cheek"), (1, "Right cheek")):
        cheek = transform(add(BODY, (side*.33, -.13, .43)), (1, 0, 0), UP, (0, 0, 1))
        loft(model, name, [section(.10, .12, -.18, sides=6), section(.13, .11, -.03, sides=6),
                            section(.068, .045, .28, .42, -.055, sides=6)],
             cheek, [fixed] * 3, "plate", ("flank", "warning"))

    for name, side, front in (("FL", -1, 1), ("RR", 1, -1), ("FR", 1, 1), ("RL", -1, -1)):
        hip = (side*.36, .86, front*.3528)
        knee = (side*.88613, .98608, front*.49734)
        foot = (side*.72, 0, front*.49)
        upper, lower, contact = (model.joint(f"{joint}_{name}", position)
                                 for joint, position in zip(("Upper", "Lower", "Foot"), (hip, knee, foot)))
        thigh_axis, shin_axis = unit(sub(knee, hip)), unit(sub(foot, knee))
        hinge = unit(cross(thigh_axis, shin_axis))
        thigh = transform(hip, hinge, cross(thigh_axis, hinge), thigh_axis)
        shin = transform(knee, hinge, cross(shin_axis, hinge), shin_axis)
        axle = transform(knee, cross(shin_axis, hinge), shin_axis, hinge)

        loft(model, name + " Thigh",
             [section(.095, .09, -.07, sides=6), section(.165, .125, .13, sides=6),
              section(.072, .084, .59, .45, .027, sides=6)],
             thigh, [rigid(upper)] * 3, "armor", ("joint", "flank"))
        loft(model, name + " Piston",
             [section(.053, .061, .12, y=-.12, sides=4),
              section(.045, .047, .68, y=-.09, sides=4)],
             shin, [rigid(lower)] * 2, "piston", ("joint", "joint"))
        loft(model, name + " Knee",
             [section(.088, .088, -.142, sides=6), section(.122, .122, 0, sides=6),
              section(.088, .088, .142, sides=6)],
             axle, [rigid(lower)] * 3, "joint", ("warning", "warning"))
        loft(model, name + " Shin",
             [section(.086, .105, .03, sides=6), section(.13, .145, .20, .50, .03, sides=6),
              section(.067, .092, .57, .41, .02, sides=6), section(.039, .048, .91, .50, sides=6)],
             shin, [rigid(lower)] * 4, "plate", ("flank", "plate"), tip=(foot, rigid(contact)))
    return model


def paint_layout(charts):
    origins = {}
    for part, positions in PAINT_ORIGINS.items():
        origins.update(zip((part, *end_names(part)), positions))
    return Layout(40, tuple(Island(*origins[chart.name]) for chart in charts))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--guide", type=Path)
    inputs = parser.add_mutually_exclusive_group()
    inputs.add_argument("--paint", type=Path, help="high-resolution texture in the original paint layout")
    inputs.add_argument("--atlas", type=Path, help="existing atlas in the packed layout")
    parser.add_argument("--atlas-output", type=Path, help="write the rebaked atlas")
    parser.add_argument("--model", type=Path)
    args = parser.parse_args()
    if args.atlas_output and not args.paint:
        parser.error("--atlas-output requires --paint")
    model = model_titan()
    painted = model.charts
    for chart in painted:
        chart.measure()
    model.charts, paint_indices = split_charts(painted, {"Carapace"})
    layout = packed_layout(model.charts)
    print(f"Packed {len(model.charts)} UV islands at {layout.density} texels per model unit")
    atlas = None
    if args.paint:
        source = paint_layout(painted)
        atlas = bake_atlas(model.charts, paint_indices, painted, source, layout, args.paint)
        if args.atlas_output:
            atlas.save(args.atlas_output, optimize=True)
    if args.guide:
        paint_guide(model.charts, layout, args.guide)
    if args.model:
        package_model(model, layout, args.model, atlas, args.atlas)


if __name__ == "__main__":
    main()
