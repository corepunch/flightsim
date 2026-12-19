# Half-box vehicle generator

Run `python3 -B games/harbor-district/Tools/Vehicles/prove-box-cars.py` from the repository root.
It checks all eleven profiles in memory and prints triangle and finish counts.
Add `--output build/BoxCars` to keep the editable meshes and preview maps.
Pillow is the only dependency beyond the existing car tools. No scene or renderer runs.

## Shape

The [car recipe](../panel_car/box.py) uses the existing fitted dimensions and
wheel sampling tolerance. Cut the top of a half-box at the cowl and rear glass,
extrude the middle to the roof and cut the cabin at its pillars.
For the SUVs, lower the rocker panels 80 mm and lift the beltline and cabin
fittings 135 mm. Keep the roof, wheel centres and tire radii in place.
Crown the hood, roof and rear deck in both directions before insetting the
panes. The windshield follows the cowl and roof samples. Each door uses the
same roof rail as its opening. Clip the upper corners and inset the side
glass a second time to form an 18 mm surround with a 6 mm recess.
Leave 84 mm of paint at each edge of the windshield and 94 mm at each
edge of the rear glass before fitting the seals. Widen the base of each
quarter window's rear pillar with the slope of the rear glass. Clip the
lower rear corner of the near window before insetting its seal.
The windshield and rear glass use the first inset for their surrounds.
Bow the cowl, roof ends and rear shelf across the car, then bridge the top
and bottom with quads. At the centre of each pane, bow the middle row
outward another 36 mm along the surface normal, tapering to zero at the posts.
Leave the mirror seam open so there is no vertical bar through either pane.

Sweep the shoulder and bumper profiles around the corners. Place the lamp
strips 12 mm above the bumper caps. Split the flanks and wheel lips at the
heights of the upper and lower rubber edges so the side molding meets the
bumper returns. Both levels have projecting bumpers. The near shell budget
is 1,500 triangles, including glazing, trim, molding, liners and floor. Each arch replaces an
edge shared by the floor and flank, so the recess closes against the wheel liner.
Mirror once across X = 0. Keep named polygons until export so a concave flank
can be triangulated around the openings.

This follows the [B3D101 half-cube exercise](https://www.b3d101.org/en/2.8/Learn/Blender2.8/car.html)
and the [What Make Art box-modeling tutorial](https://whatmakeart.com/3d-modeling/blender/low-poly-car-modeling-blender/).
The wheel openings use the known axle locations and radii directly.

## Bake

[Details](../panel_car/box_detail.py) work in metres on the unwrapped surfaces.
For example, `select("hood", "deck").outer()` removes internal edges before
applying trim. The door cuts and handle positions come from the actual
door sills. The seams stop at the wheel lips. The door, hood and deck seams
use a 3 mm recess with 14 mm bevels. Bake their highlights and shadows
into the paint shading before tinting the body. The axles and overhangs locate
the amber and red markers. Negative emboss depth presses a recess.
The bevel operation expects convex faces. A strip is a set of rectangular faces.

The [baker](../panel_car/box_paint.py) traces ambient occlusion on the near
shell with its tires and the ground. It skips transparent glass. A bright
shoulder and dark sill shape the paint. Relief normals supply highlights and
shadows at four samples per axis. The baker discards the relief polygons
after downsampling. It draws the front and rear lamps with the Harbor lamp
routines and overlays the hardware on the shaded paint. The grille and
one or two headlight pairs span the nose through the rounded corners.
The amber indicators sit on the flat sides. All 16 finishes
share these layers. Burgundy adds a cream stripe across the three crowns.

Each finished map is 256 × 256 RGB. The side uses 252 × 92 texels along the
length and height, the top uses 252 × 60 along the length and half-width, and
each end uses 124 × 92 across its full width and height. Both sides share one
map. Clamp UVs and use the two-texel gutters.

The local San Andreas PC EU disc provided metadata only. The Admiral, Premier
and Glendale reference shared 256 × 256 generic and grunge maps and a 128 × 128
light map. Their own texture dictionaries contain interior and wheel maps.
The Savanna also has a 128 × 128 remappable body map. The
[Multi Theft Auto modding notes](https://forum.multitheftauto.com/topic/118473-knowledgebase-modding-faq-and-help-thread/)
describe how the shared dirt map is used. The proof shows clean paint. The game applies wear and company graphics at runtime.

## Proof output

Each profile has one `body.json` with `near`, `far` and `paints`. Each polygon
lists indices into `positions` in metres. Its triangles index that polygon's own
corners. Body UVs use the same corner order, with the origin at top left.
Each level's `meshes` groups polygon indices into `body`, `windowTrim`, `molding`, `glass`
and `liner`. Only the body samples the paint atlas. Window seals share the
`molding` material with the rub strips and remain separately selectable.

The [cabin adapter](../panel_car/box_cabin.py) runs the existing Harbor
interior recipe for each profile and detail level. It fits the dashboard
lip, door cards and footwells to this shell. Each level's `cabin` contains
separate indexed parts with positions, normals and UVs. Cabin triangles
are counted separately. The `materials` table references upholstery relative
to `Data/Vehicles`. Draw the opaque shell and cabin first, then blend the
double-sided glass at 32% opacity, back faces before front faces.

## Game output

The [fleet cooker](../cook-vehicles.py) uses these same polygons and
adds hinged panels, an engine tray for cars with opening hoods and
continuous underbody UVs. Vehicles share mechanical maps. The game
keeps one shade map and one transparent detail map per car for all
paint and wear variants. See [vehicle art](../../../VEHICLES.md) for
build and review commands.
