# Half-box car experiment

Run `python3 -B Games/HarborDistrict/Tools/prove-box-cars.py` from the repository root.
It checks all eleven profiles in memory and prints triangle and finish counts.
Add `--output build/BoxCars256` to keep the experimental meshes and maps.
Pillow is the only dependency beyond the existing car tools. No scene or renderer runs.

## Shape

The [car recipe](../panel_car/box.py) uses the existing fitted dimensions and
wheel sampling tolerance. Cut the top of a half-box at the cowl and rear glass,
extrude the middle to the roof, cut the cabin at its pillars and inset the panes.
Crown the hood, roof and rear deck in both directions. Sweep the rounded
shoulder and bumper profiles around the corners. The near mesh has a raised
lip around each wheel and a rolled return above and below each bumper.
Both levels have projecting bumpers. The near shell budget is 1,500 triangles,
including glazing, liners and floor. Each arch replaces an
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
use the existing Harbor lamp strips. The ImageGen bake uses the
[material sheet](PanelMaterials/BoxFinish.png) for upper paint and lamps and
the [clean side plate](PanelMaterials/BoxSide.png) for the full flank. Axle,
arch, floor and belt coordinates fit the plate to each profile. The two-door
bake stretches the front leaf through the second handle. Glass remains separate.
The high shoulder, dark sill, door hardware and marker lights come from the
side plate. The burgundy finish has a cream stripe across the three crowns.

Each finished map is 256 × 256 RGB. The side uses 252 × 92 texels along the
length and height, the top uses 252 × 60 along the length and half-width, and
each end uses 124 × 92 across its full width and height. Both sides share one
map. Clamp UVs and use the two-texel gutters. The source sheets are tool inputs.

The local San Andreas PC EU disc provided metadata only. The Admiral, Premier
and Glendale reference shared 256 × 256 generic and grunge maps and a 128 × 128
light map. Their own texture dictionaries contain interior and wheel maps.
The Savanna also has a 128 × 128 remappable body map. The
[Multi Theft Auto modding notes](https://forum.multitheftauto.com/topic/118473-knowledgebase-modding-faq-and-help-thread/)
describe how the shared dirt map is used. This experiment uses clean paint throughout.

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

### Side plate source

A wide landscape game texture source, one perfectly orthographic left SIDE ELEVATION of the sheet metal of an original 1980s boxy four door sedan, nose to the LEFT. A single flat diffuse texture plate for UV mapping, very wide 3:1 canvas. Center the entire shell, filling the width as tightly as possible. No perspective at all. Flat even indirect lighting, no cast shadows or scenery. Light ivory silver metallic paint, old and very lived-in. Clearly visible reddish brown flaking rust, bubbling paint along both wheel arch lips, on the bottom edges of doors, at seams and along the rocker panel. Dried tan dirt, gritty road spray, gravel scars, fine scratches and vertical dark grime streaks below metal handles. More dirt behind each wheel, clean lighter upper paint for contrast. Slightly arched long hood, roof and short trunk. Classic recessed rectangular chrome handles, real panel gaps, dark narrow black and chrome rub strip running along lower third. Slim chrome bumpers, tiny amber front side marker, red rear side marker. No lettering or logos. The glass openings and the empty semicircular wheel arches are pure solid black cutouts, against the same flat pure black background. No wheels, tires, steering, mirrors or interior. Only the metal shell. No other views, no floor, no borders, no text. High detail photorealistic weathered car paint as a flat game asset.

### BoxSide.png

Edit this ORIGINAL flat vehicle side texture atlas in place for a game. Repair the sedan to factory-clean condition. Remove ALL rust, corrosion, dirt, dents, scratches, mud, aging, stains and door handle streaks everywhere including wheel arch lips and rocker panels. Smooth clean solid pearl silver-white glossy enamel paint. Classic low-poly game albedo: broad crisp bright horizontal highlight following the shoulders across the whole side, mid-tone pale silver doors shading down toward rich dark grey at bottom rockers, restrained dark recessed panel gaps and chrome highlights. Keep clean chrome handles, black and chrome side molding, the amber and red markers, crisp wheel arches and shiny bumpers. Preserve the EXACT same orthographic silhouette, every landmark, black background, black empty windows and wheel cutouts. Same 3:1 wide dimensions, same scale, no wheels, no floor, no perspective, no text.
