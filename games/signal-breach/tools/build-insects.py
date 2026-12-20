#!/usr/bin/env python3
"""Build the insect-inspired enemy rigs, UV guides, and 256-pixel atlases."""
import argparse
from pathlib import Path

from enemy_mesh import (
    UP, EnemyMesh, add, average, bake_atlas, cross, loft, package_model,
    packed_layout, paint_guide, rigid, section, split_belt, split_charts, transform, unit,
)


def shell(model, name, joint, outline, surface, lift):
    """Make a thin, faceted plate with a separate underside chart."""
    surface_uv = [(x, -z) for x, _, z in outline]
    profile_center = average(outline)
    top_center = add(profile_center, (0, lift, 0))
    bottom_center = add(profile_center, (0, -lift*.4, 0))
    weight = [rigid(joint)] * 3
    for name, center, finish in ((name, top_center, surface), (name + " underside", bottom_center, "flank")):
        chart = model.chart(name, finish)
        for i in range(len(outline)):
            j = (i + 1) % len(outline)
            chart.extend([outline[i], outline[j], center], weight,
                         [surface_uv[i], surface_uv[j], average(surface_uv)], profile_center)


def body_loft(model, name, rings, cover, ends, center=(0, 0, 0)):
    axis = transform(center, (1, 0, 0), UP, (0, 0, 1))
    loft(model, name, rings, axis, [rigid(0)] * len(rings), cover, ends)


def eyed_head(model, width, z, color):
    body_loft(model, "Face armor", [
        section(width, .24, z-.20, .5, sides=6),
        section(width*.94, .22, z, .45, sides=6),
        section(width*.70, .14, z+.10, .45, sides=6),
    ], "plate", ("rubber", "flank"))
    for side, name in ((-1, "Left eye"), (1, "Right eye")):
        axis = unit((side*.7, .36, 1))
        across = unit(cross(UP, axis))
        eye = transform((side*width*.63, .05, z+.015), across, cross(axis, across), axis)
        rings = [section(width*.44, .145, 0, .4, sides=6),
                 section(width*.35, .121, .095, .38, sides=6)]
        loft(model, name, rings, eye, [rigid(0)] * 2, color, ("flank", color))


def skitter():
    model = EnemyMesh("Skitter", "Body", (0, 0, 0))
    body_loft(model, "Thorax", [
        section(.31, .19, -.58, y=.025),
        section(.43, .32, -.28, .5),
        section(.42, .28, .27, .45),
        section(.30, .20, .50, .5),
    ], "armor", ("vents", "flank"))
    body_loft(model, "Abdomen", [
        section(.055, .061, -1.67, .5, .15, sides=6),
        section(.102, .081, -1.38, .5, .055, sides=6),
        section(.134, .111, -1.06, .5, sides=6),
        section(.18, .150, -.78, .5, sides=6),
        section(.24, .167, -.45, .5, sides=6),
    ], "armor", ("plate", "flank"))
    eyed_head(model, .42, .62, "green optic")
    for side, suffix in ((-1, "L"), (1, "R")):
        for name, pivot, span, sweep in (
            ("Wing", (side*.27, .16, .15), 1.67, .24),
            ("Forewing", (side*.28, .14, -.25), 1.46, .39),
        ):
            joint = model.joint(f"{name}_{suffix}", pivot)
            coords = [
                (0, 0, -.09), (.32, 0, .09), (span*.80, .02, -sweep*.39),
                (span, -.025, -sweep), (span*.82, -.036, -sweep-.145),
                (.47, -.01, -sweep-.19),
            ]
            outline = [add(pivot, (side*x, y, z)) for x, y, z in coords]
            shell(model, f"{name} {suffix}", joint, outline, "membrane", .027)
    return model


def sentry():
    model = EnemyMesh("Sentry", "Body", (0, 0, 0))
    body_loft(model, "Abdomen", [
        section(.30, .21, -.87, .50, -.04),
        section(.65, .25, -.53, .42, -.055),
        section(.64, .29, .20, .48, -.063),
        section(.39, .21, .53, .42, -.035),
    ], "flank", ("vents", "plate"))
    body_loft(model, "Signal spine", [
        section(.19, .11, -.67, .4, .115, sides=6),
        section(.21, .17, -.44, .42, .15, sides=6),
        section(.21, .17, .33, .42, .15, sides=6),
    ], "warning", ("vents", "flank"))
    eyed_head(model, .36, .64, "amber optic")
    for side, suffix in ((-1, "L"), (1, "R")):
        pivot = (side*.22, .17, .36)
        cover = model.joint(f"Cover_{suffix}", pivot)
        outline = [(side*x, y, z) for x, y, z in (
            (.055, .22, .40), (.39, .22, .40), (.68, .14, .12),
            (.72, .11, -.37), (.43, .12, -.87), (.14, .13, -.91), (.075, .23, -.65),
        )]
        shell(model, f"Elytron {suffix}", cover, outline, "armor", .23)
        wing_pivot = (side*.37, .04, -.03)
        wing = model.joint(f"Wing_{suffix}", wing_pivot)
        outline = [(side*x, y, z) for x, y, z in (
            (.34, .04, .13), (.74, .03, -.05), (1.51, 0, -.29),
            (1.79, 0, -.63), (1.42, -.025, -.82), (.58, -.02, -.68),
        )]
        shell(model, f"Hindwing {suffix}", wing, outline, "membrane", .035)
        for i, z in enumerate((.32, -.02, -.40), 1):
            # Tucked articulated hardware leaves the broad elytra readable from above.
            outline = [(side*x, y, z+dz) for x, y, dz in (
                (.47, -.11, .13), (.72, -.14, .10), (.84, -.27, -.02),
                (.66, -.30, -.15), (.48, -.20, -.10),
            )]
            shell(model, f"Leg {suffix}{i}", 0, outline, "plate", .05)
    return model


def roller():
    model = EnemyMesh("Roller", "Body", (0, 0, 0))
    # The curled shell stays close to a sphere through a full revolution.
    rings = [
        section(.25, .25, -.78, .5),
        section(.57, .56, -.56, .48),
        section(.72, .68, -.28, .50),
        section(.78, .72, 0, .50),
        section(.72, .67, .28, .50),
        section(.58, .54, .52, .48),
        section(.32, .32, .68, .46),
    ]
    body_loft(model, "Curled segmented shell", rings, "armor", ("vents", "flank"))
    model.charts[0].measure()
    model.charts[:1] = split_belt(model.charts[0])
    eyed_head(model, .33, .71, "violet optic")
    return model


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    models = {"skitter": skitter, "sentry": sentry, "roller": roller}
    parser.add_argument("enemy", choices=models)
    parser.add_argument("--guide", type=Path, help="write the packed UV guide")
    parser.add_argument("--paint-guide", type=Path, help="write the original UV guide used for painting")
    parser.add_argument("--paint", type=Path, help="high-resolution painting in the original UV layout")
    parser.add_argument("--atlas-output", type=Path, help="write the runtime atlas as a PNG")
    parser.add_argument("--model", type=Path)
    args = parser.parse_args()
    if args.atlas_output and not args.paint:
        parser.error("--atlas-output requires --paint")
    model = models[args.enemy]()
    painted = model.charts
    for chart in painted:
        chart.measure()
    source = packed_layout(painted)
    split_parts = {"Thorax", "Abdomen"} if args.enemy == "skitter" else set()
    model.charts, indices = split_charts(painted, split_parts)
    layout = packed_layout(model.charts, try_contact=True)
    if args.paint_guide:
        paint_guide(painted, source, args.paint_guide)
    if args.guide:
        paint_guide(model.charts, layout, args.guide)
    atlas = None
    if args.paint:
        atlas = bake_atlas(model.charts, indices, painted, source, layout, args.paint)
        if args.atlas_output:
            atlas.save(args.atlas_output, optimize=True)
    print(f"{model.name}: {len(model.charts)} islands at {layout.density} texels per model unit")
    if args.model:
        package_model(model, layout, args.model, atlas)


if __name__ == "__main__":
    main()
