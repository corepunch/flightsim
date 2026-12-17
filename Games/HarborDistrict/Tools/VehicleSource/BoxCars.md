# Half-box car experiment

Run `python3 -B Games/HarborDistrict/Tools/prove-box-cars.py` from the repository root.
It checks all eleven profiles in memory and prints triangle and finish counts.
Add `--output build/BoxCars` to keep the experimental meshes and maps.
Pillow is the only dependency beyond the existing car tools. No scene or renderer runs.

## Shape

The [car recipe](../panel_car/box.py) uses the existing fitted dimensions and
wheel sampling tolerance. Cut the top of a half-box at the cowl and rear glass,
extrude the middle to the roof, cut the cabin at its pillars and inset the panes.
Crown the hood, roof and rear deck in both directions. Each arch replaces an
edge shared by the floor and flank, so the recess closes against the wheel liner.
Mirror once across X = 0. Keep named polygons until export so a concave flank
can be triangulated around the openings.

This follows the [B3D101 half-cube exercise](https://www.b3d101.org/en/2.8/Learn/Blender2.8/car.html)
and the [What Make Art box-modeling tutorial](https://whatmakeart.com/3d-modeling/blender/low-poly-car-modeling-blender/).
The wheel openings use the known axle locations and radii directly.

## Bake

[Details](../panel_car/box_detail.py) work in metres on the unwrapped surfaces.
For example, `select("hood", "deck").outer()` removes internal edges before
applying trim. `glass.outer().trim(.034).emboss(.009, .011)` makes a 34 mm band
with a 9 mm raised cap and 11 mm bevels. Negative depth presses a recess.
The bevel operation expects convex faces. A strip is a set of rectangular faces.
The [baker](../panel_car/box_paint.py) uses their normals for highlights and
shadows at four samples per axis and discards the relief geometry.

Both sets share the same 16 paint colors, UVs and relief. Procedural finishes
use the existing Harbor lamp strips. ImageGen finishes use the original
[material sheet](PanelMaterials/BoxFinish.png) for paint grain and lamps, plus
a shared wear mask from the [side sheet](PanelMaterials/BoxWear.png).
Only the sill and front arch supply wear. The bake scales those patches to the
body and each tire, with four increasing wear strengths across the palette.
The rest of the source sedan, including its door cuts, stays out of the texture.

Each finished map is 128 × 128 RGB. The side uses 124 × 48 texels along the
length and height, the top uses 124 × 28 along the length and half-width, and
each end uses 60 × 40 across its full width and height. Both sides share one
map. Clamp UVs and use the two-texel gutters. The source sheets are tool inputs.

The local San Andreas PC EU disc provided metadata only. The Admiral, Premier
and Glendale reference shared 256 × 256 generic and grunge maps and a 128 × 128
light map. Their own texture dictionaries contain interior and wheel maps.
The Savanna also has a 128 × 128 remappable body map. The
[Multi Theft Auto modding notes](https://forum.multitheftauto.com/topic/118473-knowledgebase-modding-faq-and-help-thread/)
describe how the shared dirt map is used. Harbor bakes its own wear into each
experimental finish.

## Output

Each profile has one `body.json` with `near`, `far` and `paints`. Each polygon
lists indices into `positions` in metres. Its triangles index that polygon's own
corners. Body UVs use the same corner order, with the origin at top left.
Glass and liners have separate material IDs. Wheels, engine, interior, hinges
and runtime shading are outside this shell experiment. The game still uses
its existing version 4 assets and cooker.

## Built-in ImageGen prompts

### BoxFinish.png

A square game texture source atlas, flat orthographic diffuse artwork only. Four equal horizontal rectangular strips stacked perfectly edge to edge, each fills the full width and exactly 25 percent of the height. No gaps or borders. Each strip is laid flat like a scan. Original 1980s American sedan, realistic hand-painted textures optimized to read at tiny game resolution. Clean ivory silver painted metal, dark graphite rubber, brushed chrome, headlamps and red tail lights.
Top quarter: uninterrupted gently worn ivory silver automotive paint sheet, subtle long horizontal stamped character line, subtle grime fading in at the bottom, no doors, windows, wheels, handles, or cutouts.
Second quarter: a broad ivory silver metal hood skin with two subtle symmetric pressed ridges running horizontally left to right, no vents, no objects.
Third quarter: one full-width front fascia only, left amber signal, paired rectangular white sealed beam lights, black grille with chrome slats centered, paired rectangular lights and amber corner signal at right. All details fill strip from edge to edge.
Bottom quarter: one full-width rear light assembly only. Wide red rectangular taillight banks on left and right with slim white reversing lenses inset, centered cream blank license plate recessed in a dark panel.
Crisp readable highlights, balanced contrast. No text, numbers, logos or watermark. No whole car, perspective, background, or mockup.

### BoxWear.png

A wide landscape game texture source, one perfectly orthographic left SIDE ELEVATION of the sheet metal of an original 1980s boxy four door sedan, nose to the LEFT. A single flat diffuse texture plate for UV mapping, very wide 3:1 canvas. Center the entire shell, filling the width as tightly as possible. No perspective at all. Flat even indirect lighting, no cast shadows or scenery. Light ivory silver metallic paint, old and very lived-in. Clearly visible reddish brown flaking rust, bubbling paint along both wheel arch lips, on the bottom edges of doors, at seams and along the rocker panel. Dried tan dirt, gritty road spray, gravel scars, fine scratches and vertical dark grime streaks below metal handles. More dirt behind each wheel, clean lighter upper paint for contrast. Slightly arched long hood, roof and short trunk. Classic recessed rectangular chrome handles, real panel gaps, dark narrow black and chrome rub strip running along lower third. Slim chrome bumpers, tiny amber front side marker, red rear side marker. No lettering or logos. The glass openings and the empty semicircular wheel arches are pure solid black cutouts, against the same flat pure black background. No wheels, tires, steering, mirrors or interior. Only the metal shell. No other views, no floor, no borders, no text. High detail photorealistic weathered car paint as a flat game asset.
