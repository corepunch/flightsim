#!/usr/bin/env python3
"""Build the insect-inspired enemy rigs, UV guides, and 256-pixel atlases."""
import argparse
import math
from pathlib import Path

from enemy_mesh import (
    UP, EnemyMesh, add, average, bake_atlas, cross, loft, package_model,
    packed_layout, paint_guide, rigid, scale, section, split_belt, split_charts, sub, transform, unit,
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


def hook(model, name, side, path, finish, joint=0):
    """Sweep a tapered limb from inside the body to a sharp tip."""
    chart = model.chart(name, finish)
    centers = [(x*side, y, z) for x, y, z, _ in path]
    previous = None
    distance = 0
    facets = 8
    for i, (center, (_, _, _, radius)) in enumerate(zip(centers, path)):
        tangent = unit(sub(centers[min(i+1, len(path)-1)], centers[max(i-1, 0)]))
        across = unit(cross(tangent, UP)) if not previous else unit(cross(up, tangent))
        up = cross(tangent, across)
        ring = []
        for j in range(facets):
            angle = j * math.tau / facets
            radial = add(scale(across, math.cos(angle)), scale(up, math.sin(angle)))
            ring.append(add(center, scale(radial, radius)))
        if previous:
            end = distance + math.dist(center, centers[i-1])
            for j in range(facets):
                k = (j+1) % facets
                points = [previous[j], previous[k], ring[k]]
                u, v = j*.052, (j+1)*.052
                uv = [(u, distance), (v, distance), (v, end)]
                if radius:
                    points.append(ring[j])
                    uv.append((u, end))
                chart.extend(points, [rigid(joint)]*len(points), uv, average(centers[i-1:i+1]))
            distance = end
        previous = ring


def oval(width, height, z, y=0, sides=14):
    # Put the seam underneath the insect.
    return [(width*math.sin(math.tau*j/sides), y-height*math.cos(math.tau*j/sides), z)
            for j in range(sides)]


def wing_case(model, suffix, side):
    """Arched elytra with a narrow ridge down the spine and a rolled outer edge."""
    joint = model.joint("Cover_"+suffix, (side*.18, .32, .03))
    top = model.chart("Elytron "+suffix, "armor")
    bottom = model.chart("Lining "+suffix, "flank")
    sections = [
        # z, inner x, outer x, center height, rim height
        (.12, .023, .34, .39, .31), (.04, .016, .52, .48, .17),
        (-.17, .013, .64, .54, .12), (-.36, .016, .66, .52, .095),
        (-.57, .025, .59, .46, .06), (-.76, .045, .47, .36, .04),
        (-.94, .08, .31, .23, .02), (-1.085, .14, .20, .09, .04),
    ]
    rows = []
    for z, inner, outer, crown, rim in sections:
        row = []
        for x, lift in ((0, .87), (.08, .96), (.25, 1), (.5, .92),
                        (.73, .75), (.89, .51), (.97, .24), (1, 0)):
            row.append((side*(inner+(outer-inner)*x), rim+(crown-rim)*lift, z))
        rows.append(row)
    for near, far in zip(rows, rows[1:]):
        for j in range(len(near)-1):
            points = [near[j], near[j+1], far[j+1], far[j]]
            uv = [(x, -z) for x, _, z in points]
            center = average(points)
            top.extend(points, [rigid(joint)]*4, uv, sub(center, UP))
            lining = [add(p, (0, -.035*math.sin(math.pi*k/(len(near)-1)), 0))
                      for p, k in zip(points, (j, j+1, j+1, j))]
            bottom.extend(lining, [rigid(joint)]*4, uv, add(center, UP))


def sentry():
    model = EnemyMesh("Sentry", "Body", (0, 0, 0))
    body_loft(model, "Abdomen", [
        oval(.08, .09, -1.02), oval(.29, .20, -.81),
        oval(.48, .31, -.54), oval(.56, .39, -.22),
        oval(.50, .35, .02), oval(.32, .26, .23),
    ], "flank", ("rubber", "flank"))
    body_loft(model, "Mantle", [
        oval(.38, .32, -.035), oval(.57, .41, .105, .07),
        oval(.59, .385, .19, .07), oval(.51, .33, .315, .055),
        oval(.39, .28, .40, .03), oval(.29, .23, .445),
    ], "plate", ("flank", "rubber"))
    body_loft(model, "Head", [
        oval(.24, .20, .33), oval(.39, .285, .48, .025),
        oval(.42, .27, .56), oval(.34, .21, .71, -.04),
        oval(.195, .13, .80, -.075), oval(.089, .08, .86, -.095),
    ], "flank", ("rubber", "rubber"))
    for side, suffix in ((-1, "L"), (1, "R")):
        # Eyes taper inward at the front of the brow.
        axis = unit((-side*.58, -.28, 1))
        across = unit(cross(UP, axis))
        eye = transform((side*.287, .155, .613), across, cross(axis, across), axis)
        rings = [oval(w, h, z, sides=10) for w, h, z in
                 ((.04, .04, -.178), (.106, .09, -.113), (.12, .102, -.04),
                  (.105, .086, .062), (.061, .054, .141), (.022, .02, .185))]
        loft(model, "Eye "+suffix, rings, eye, [rigid(0)]*len(rings), "amber optic", ("rubber", "amber optic"))
        jaw = model.joint("Jaw_"+suffix, (side*.245, -.066, .65))
        hook(model, "Fang "+suffix, side, [
            (.225, -.06, .63, .115), (.315, -.075, .73, .11),
            (.376, -.065, .835, .09), (.39, -.04, .939, .072),
            (.35, .014, 1.036, .05), (.265, .071, 1.097, .032), (.13, .134, 1.14, 0),
        ], "piston", jaw)
        hook(model, "Barb "+suffix, side, [
            (.35, -.052, .85, .052), (.29, -.048, .90, .034), (.20, -.015, .938, 0),
        ], "piston", jaw)
        hook(model, "Feeler "+suffix, side, [
            (.35, .045, .53, .037), (.49, .15, .55, .033), (.58, .26, .47, .026),
            (.63, .36, .30, .018), (.66, .43, .065, 0),
        ], "joint")
        for i, (z, sweep) in enumerate(((.235, .282), (-.02, .008), (-.28, -.245))):
            joint = model.joint(f"Leg{i}_{suffix}", (side*.37, -.085, z))
            hook(model, f"Leg {suffix}{i}", side, [
                (.32, -.09, z, .097), (.53, -.08, z+.35*sweep, .073),
                (.70, .01, z+.64*sweep, .102), (.82, .058, z+sweep, .07),
                (.87, -.026, z+1.12*sweep, .045), (.92, -.225, z+1.25*sweep, .056),
                (.89, -.415, z+1.46*sweep, .036), (.762, -.595, z+1.55*sweep, 0),
            ], "joint", joint)
        wing_case(model, suffix, side)
        wing = model.joint("Wing_"+suffix, (side*.41, .064, .01))
        outline = [(side*x, y, z) for x, y, z in (
            (.42, .06, .045), (.72, .07, -.005), (.94, .05, -.13),
            (1.072, .04, -.285), (1.08, .025, -.386), (1.01, .01, -.49),
            (.875, .015, -.609), (.73, .02, -.57), (.53, .045, -.32),
        )]
        shell(model, "Hindwing "+suffix, wing, outline, "membrane", .033)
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
    atlas = None
    if args.enemy == "sentry":
        from sentry_uv import guide, projection
        layout = projection(model.charts)
        for output in (args.guide, args.paint_guide):
            if output:
                guide(model.charts, output)
        if args.paint:
            from PIL import Image
            from enemy_mesh import ATLAS_SIZE
            with Image.open(args.paint) as paint:
                atlas = paint.convert("RGB").resize((ATLAS_SIZE, ATLAS_SIZE), Image.Resampling.LANCZOS)
    else:
        source = packed_layout(painted)
        split_parts = {"Thorax", "Abdomen"} if args.enemy == "skitter" else set()
        model.charts, indices = split_charts(painted, split_parts)
        layout = packed_layout(model.charts, try_contact=True)
        if args.paint_guide:
            paint_guide(painted, source, args.paint_guide)
        if args.guide:
            paint_guide(model.charts, layout, args.guide)
        if args.paint:
            atlas = bake_atlas(model.charts, indices, painted, source, layout, args.paint)
    if args.atlas_output:
        atlas.save(args.atlas_output, optimize=True)
    print(f"{model.name}: {len(model.charts)} islands at {layout.density} texels per model unit")
    if args.model:
        smooth = [c.name for c in model.charts] if args.enemy == "sentry" else ()
        package_model(model, layout, args.model, atlas, smooth_charts=smooth)


if __name__ == "__main__":
    main()
