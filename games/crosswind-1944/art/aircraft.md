# Building Crosswind aircraft

The twelve aircraft follow the [Signal Breach character workflow](../../signal-breach/models/README.md).
Model the silhouette, give each visible surface a place on the texture, and
paint the fine details there. Crosswind keeps one OBJ, one MTL and one
512 × 512 RGB skin per aircraft in [models](../models). The skin includes
ambient occlusion (AO). The engine supplies the lighting and moving propellers.

## Regenerate a model

Run these commands from the repository root on macOS with Python 3, Pillow
and the Apple command line tools. The engine preview also needs the project's
native build dependencies and a Metal-capable Mac.

```sh
python3 games/crosswind-1944/art/build_aircraft.py --only P38Lightning B17Fortress --guides build/aircraft-guides
python3 tools/validate_ships.py
python3 games/crosswind-1944/tests/review-aircraft.py --check p38j b17g
python3 games/crosswind-1944/tests/review-aircraft.py --out build/aircraft-views p38j b17g
```

Omit `--only` to rebuild the fleet. Omit `--guides` to skip the separate
inspection layers. The generator takes case-sensitive **mesh stems**. The
reviewer takes **ship IDs** from the [aircraft roster](../ARCHITECTURE.md#aircraft).
For example, [p38j.json](../data/ships/p38j.json) selects `P38Lightning` in
both its `mesh` and `texture` fields. Edit the generators and regenerate the
assets so changes survive the next build.

## Shape the airframe

1. In [build_aircraft.py](build_aircraft.py), start with a similar aircraft
   and register the factory in `aircraft_types`. Work in metres with +Y up
   and the nose on +Z. Convert ship-space attachments to OBJ coordinates
   with `(-x, y, -z)`.
2. Build the fuselage, canopy and nacelles with `body`. Order the circular
   or elliptical sections from tail to nose. Each section gives
   `(z, center_y, radius_x, radius_y)`. Give each shell a paint chart with
   `part`. Long painted shells receive intermediate rings to soften the profile.
   Use `intake=True` or `exhaust=True` for recessed openings.
3. Define each wing from root to tip with
   `(x, center_y, leading_z, chord, thickness)`. Set `main=True` on the main
   wing so the painter can place markings in metres. Use `fin` and `tail`
   for the vertical and horizontal stabilizers. Join centreline halves without
   interior caps. Seat wing roots, glass and gun mounts in the supporting shell.
4. Put the propeller hubs, blade count and radius in the ship definition.
   [ShipView](../../../sources/render/ShipView.m) builds the spinning blades.
   Align modeled muzzles and exhaust openings with the ship's guns and nozzles.
5. The exporter writes independent position, UV and normal indices. Normals
   are weighted by the angle at each triangle corner. Neighbouring faces
   sharing an edge blend up to a 60° change in direction. Sharper edges retain
   separate normals. A texture seam can therefore cross a smooth fuselage.

## Paint the skin

Add a livery to `SCHEMES` in [paint_aircraft.py](paint_aircraft.py). Choose
the upper, shadow, underside and accent colours. Place the wing insignia
with `(x, z, radius)` in metres. Check that the entire marking fits within
the taper. Paint stripes, glazing, access covers and fasteners into the chart
to avoid floating decals.

- The atlas uses a 256-unit grid. Paint at four pixels per unit, extend edge
  colours through two units of padding, then downsample to 512 × 512.
- The body runs from nose to tail horizontally and from spine to belly
  vertically. Mirrored sides share paint, so use symmetric stencils there.
- Upper and lower wing surfaces have separate charts. The four US propeller
  aircraft use `ASYMMETRIC_WINGS` for a star on the port upper wing and
  starboard underside. Pair the correct emblem with the surface before baking.
- Reserve different chart space for parts with different contact shadows.
  Alternative fittings may reuse a rectangle across aircraft. Hardware and
  end caps sample solid swatches. Keep all triangles in one material.

## Bake and inspect

[aircraft_ao.c](aircraft_ao.c) uses the complete mesh as an occluder. For each
covered texel of its 256 × 256 mask it tests the outward hemisphere of a
96-direction sphere, weights hits by angle, and fades them out over 1.05 m.
Shared texels average their samples. Solid swatches cast shadows without
receiving unrelated shadows from other pieces of hardware.

With `--guides`, the generator exports three registered 1024 × 1024 files per
mesh. Overlay `-uv.png` on `-paint.png` to inspect seams. Check `-ao.png` for
contact shading at roots and mounts. The AO layer is filtered and enlarged
from the mask. The generator multiplies it into the paint once before resizing
the finished skin. Regenerate AO after changing geometry or UVs.

The [reviewer](../tests/review-aircraft.py) bakes selected OBJs with
`BakeModels --scenekit`, loads them through the game and stages only the
resources required for review. The check reports missing or invalid UVs,
non-unit normals, and whether triangles exhibit smooth shading. The render
command writes 1400 × 940 PNGs in four fixed studio views, with stationary
propellers and exhaust disabled.

| View | Inspect |
|---|---|
| Front quarter | Canopy seating, intake depth, spinner clearance and muzzles |
| Rear quarter | Exhaust lips, rudders, nacelle joints and AO at the tail |
| Plan | Wing taper, stripe spacing, insignia orientation and mirrored seams |
| Profile | Floating fittings, gun alignment, canopy height and propeller hubs |

Run `./tools/run-unit-checks.sh` after shared logic or ship definition changes.
It includes the attachment validator. A passing distance check can still miss a
buried muzzle, so inspect the rendered views when reviewing the art.
