# Street and interior furnishings

## Start a new model

Use the [San Andreas reference and Harbor backlog](SAN_ANDREAS_PROPS.md)
to choose a **set for one place**. The next sets are [restaurant seating
and raised flowerbeds](SAN_ANDREAS_PROPS.md#next-harbor-sets). Check the
[current kit](#cooked-kit) before adding a new mesh or finish.

1. **Write a short brief.** Name the room or street, the gameplay view,
   the object people recognize first, the supporting pieces and the clear
   path through them. Count distinct models, placements and the busiest
   visible group separately. Compare the [reference triangle counts](SAN_ANDREAS_PROPS.md#mesh-comparisons)
   for an equivalent piece or complete assembly.
2. **Choose the unit of reuse.** A movable chair needs its own origin and
   collision. A fixed booth can share one mesh, material sections and AO
   across its seats and table. Use a Scener definition for repeated parts
   within a mesh. Use placements for repeated meshes in the world. A prefab
   saves authoring work. Every exported copy still costs triangles.
3. **Block out both levels** at real dimensions with the same pivot, seam
   locations that affect the outline, openings and ground contacts. Try
   the closest existing [module](#scener-parts-and-names) first. Use a
   second material where it separates the frame from the seat, top or liner.
   Count sections across the whole group before adding another finish.
4. **Map surfaces by purpose.** Use [repeating colour](#shared-coloured-materials)
   for continuous surfaces and [packed print](#printed-text-on-models) for
   local graphics. Keep light out of both. [Bake visibility](#bake-wear-and-occlusion-separately)
   against the complete static assembly and the ground at each LOD.
5. **Register, cook and place** through the [integration checklist](#connect-a-new-prop).
   Review the result at foot and driving distance. Record both triangle
   counts, sections, any extra texture bytes, the number of copies and
   a check for the most likely failure. Update this guide and the backlog.

## Current street layout

[Street activity](../city/play.py) places street fixtures. [CityMap](../../src/CityMap.m) shares each fixture’s
position, orientation and collision with [the renderer](../../render/CityMapRenderer.m).
The cooker keeps the full reusable kit. Files needed on the streets go
to `data/street-props` and the remaining models and finishes go to
`art/StreetProps`. The bake checks validate both.

### Street lighting

Keep the mast at the surveyed sidewalk edge, with the head over the roadway.
The forked arm and pale underside of the cobra head should read against the sky.

[Shared Scener parts](../scener/lighting.xml)
set the shaft taper, arms and sockets. Each model keeps its own
lens and roof profile at the 22 m switch. The lenses reuse the phone's
64² cream tile with a separate emissive material. Steel and iron use the
existing 128² tiles. The ten models use 136,020 mesh bytes together and
add no texture bytes.

The curved [street lamp](../scener/prefabs/street/lamp.blk) uses six sides
around the mast and elbow and four in the [distant model](../scener/prefabs/street/lamp-far.blk).
The cap, post and arm share a finish. Both levels keep the 3.89 m height,
ground contact and the lens centre at (0, 3.645, 1.10) m. These two meshes
supply both the visible lamp and its shadow in the game’s Metal renderer.
All ten lamps keep their lens centres within 1 mm across the switch.
The other nine use six sides around each mast up close and four at distance.
The long arms keep the opening between the support and the tie rod.

## PS2-era triangle budgets

Use a comparable *GTA: San Andreas* prop as the complexity reference.
Choose a budget for each LOD based on the object's size on screen and how
often it repeats. The [cooked kit](#cooked-kit) lists measured Harbor counts.
Use fewer triangles whenever the simpler mesh reads equally well.

- Start with simple primitives. Keep bevels only where they visibly change
  the outline or shading at gameplay distance. Use smooth normals on curves.
- Use at most six sides around street pipes and posts. Four sides suffice
  for square tube stock and many distant supports. Sweep or extrude a
  continuous section through bends to avoid extra end caps. For example,
  each [bike rack](../scener/outdoor.xml) uses three open U shapes on two
  shared mounting rails.
- Count repeated details across the model. A continuous octagonal
  basket carries 16 textured boards. Use the complete source solid for
  baked occlusion when removing contact faces from the render mesh.
- Keep real openings and enough vertices for contact shadows. Put seams,
  wear and printed detail in textures. Simplify the distant silhouette
  and check the transition in the game camera.
- Run `python3 -B ../../plugins/city/tests/check-prop-bakes.py --audit` from games/harbor-district
  after cooking. Compare final triangle counts per LOD, including AO splits,
  with the previous model or a similar prop. Document what any increase
  buys at gameplay distance.

## Generate the kit

Edit the [furniture](../scener/prefabs/furniture) and [street](../scener/prefabs/street)
Scener prefabs. They are the source for the complete reusable prop kit. The procedural
finish exception applies only to the original kit; public-space additions reuse
photographic finishes. Use macOS with Pillow, Python 3.9+
and Xcode command line tools. The sibling Orion UI checkout must include
primitive UVs and the OBJ exporter. Run from games/harbor-district.

```sh
ui=$(cd ../../../mapview/ui && pwd)
make -C "$ui" scener
export SCENER_EXPORTER_PATH="$ui/build/exporters" DYLD_LIBRARY_PATH="$ui/build/lib"
"$ui/build/bin/scener" --check ../../plugins/city/tools/scener/prefabs/furniture/cabinet.blk
python3 -B ../../plugins/city/tools/props/pack_street_props.py --scener "$ui/build/bin/scener"
python3 -B ../../plugins/city/tests/check-prop-bakes.py --audit
bash ../../plugins/city/tests/check-street-props-render.sh /path/to/review
```

[The cooker](pack_street_props.py) builds temporary C++ tools, exports OBJ and
MTL into a work directory and writes the runtime set after every bake succeeds.
Rebuild all consumers together. A change to one book can move other print
UVs. Ship only HPR5 and JPEG files from data/street-props. No Blender step
is required.

## Model a part once

Author centimetres, +Y up, +Z forward and ground at Y = 0. Use a named object
per part. The [importer](prop_geometry.py) reads metres from OBJ and uses
the first name token for the material and the MTL colour for the finish.
Use `oak_`, `walnut_` or `ebony_` for wood. See `SLOTS` for other finishes.
Keep the origin, contact points and silhouette in the matching `-far.blk`.
The stop is small enough to use one mesh.

- [Cabinet](../scener/prefabs/furniture/cabinet.blk) instances one
  [door](../scener/prefabs/furniture/door.blk) six times. Alternate the X scale
  between 1 and −1 to move the handle without redrawing the frame. The desk
  uses the same pattern for [drawers](../scener/prefabs/furniture/drawer.blk).
- The [bench](../scener/scenes/bench.blks) and [distant bench](../scener/scenes/bench-far.blks)
  use [shared definitions](../scener/bench.xml) for legs, slats and hardware.
  Keep five seat slats with 24 mm clear gaps and three back slats with
  28 mm gaps measured along the inclined stay. Both levels keep the same
  openings. Review `Harbor-Bench.png` and `Harbor-Bench-LOD.png` from the same camera.
- Use `rect` with fillet and extrusion for a rounded tabletop. Use
  `lathe` with a `turned` role for revolved profiles. Keep handcrafted mesh rings for soft
  cushions and their stitching. Check Scener warnings before baking.

### Scener parts and names

Start with [pierBench.blk](../scener/prefabs/furniture/pierBench.blk) and
[avenue.xml](../scener/avenue.xml) for rigid parts. A minimal plank in a prefab
under either category looks like this.

```xml
<prefab up="y" front="+z">
  <include src="../../wood.xml"/>
  <use-wood_light/>
  <box name="oak_rail" material="wood_light" pos="0 2 0" size="80 4 8"/>
</prefab>
```

The box position is its centre. This rail runs along X, sits flush on the
floor and spans 128 texels along its 80 cm length. Put a repeated assembly
in a named `<define>` inside a `<library>`, declare its `<param>` values
and place the whole `<group>`. Use `${i}` for substitution and expressions
such as `{(${i}-1.5)*15.8}` for four equally spaced centres. Change pitch,
count or the length of a rail in the definition. Stretching a finished
mesh in the renderer stretches its grain, print and shadow gradients.

Object names are inputs to [build](prop_geometry.py). The first underscore
separates the finish from the role. Choose a stable role for copies and
keep the spelling and case identical between levels.

| Shape or task | Example | What the cooker does |
|---|---|---|
| Plain board or panel | `oak_rail` | Keeps the Scener net and aligns grain along the board. Build recesses from real sides, back and rim. Check all inner faces after an opening is cut. |
| Rounded outline | `oak_trim_round1` in [table.blk](../scener/prefabs/furniture/table.blk) | A filleted 2D outline extruded to thickness keeps a flat top. Add edge bevels only where the silhouette warrants them. |
| Turned hardware or curved stem | `brass_turned…`, `brass_turnedSmooth…` | Rebuilds the net around rings. The smooth role preserves profile normals. See [tables](#vary-tables-and-street-seating). |
| Soft or bent shell | Role beginning with `cushion` or exactly `elbow` | Gives each freeform part to xatlas. Keep a separate connected surface per part. |
| Repeated print | `book_` plus binding ID or [panel names](#printed-panels) | Builds a local print frame and reuses matching charts across copies and LODs. |
| Special receiver or hidden face | `oak_back`, `steel_hoodStay`, `oxblood_seat` | Exact names select geometry-specific handling in [samples](prop_bake.py). A new rail will not inherit slot probes by looking like a slat. |

Use a descriptive new role for a new shape. Before borrowing a special
name, verify its axes, exposed faces and topology match the rule. For
example, the bin hood supports have both ends embedded in horizontal surfaces.
Check triangle winding against the exported normals after mirroring.
Keep ink readable and avoid overlapping coplanar faces at joints.

### Build sofas and chairs as a set

The San Andreas [sofa](https://citwiki.com/CITtools/Objects/category/sofas/)
and [chair](https://citwiki.com/CITtools/Objects/category/chairs/) catalogues
show how a one-seat piece can carry the same arms, silhouette and upholstery
as a longer couch. Harbor uses original Scener geometry and coloured tiles.

| Set | Seating | Shared tiles |
|---|---|---|
| Lounge | Three walnut-framed seats or one, angled legs and a raked back | wood1, jacquard |
| Club | Two seats or one, rolled arms and three back pads per seat | wood_dark, leather |
| Velvet | Three seats or one, soft cushion shells | wood_dark, fabric |

Reuse a full-size module from [seating.xml](../scener/seating.xml) or
[velvet.xml](../scener/velvet.xml). Change the rail length and repeat the seat
at its original pitch. Place each module by its outer group. A placement
on a bare primitive overrides its local offset and can move a pad below the
floor. Verify the cooked bounds for both detail levels.

### Vary tables and street seating

Use the [San Andreas table catalogue](https://citwiki.com/CITtools/Objects/category/tables/)
for differences in outline, supports and shelves. The [bench references](https://citwiki.com/CITtools/Objects/category/chairs/)
include metal and timber seating. Build each variant from our own parts.
The new [table](../scener/tables.xml) and [avenue](../scener/avenue.xml) modules
share the existing tile library. Keep two material sections at each level.

| Placement | Shape | Tiles |
|---|---|---|
| Lounge | Oval inset on splayed legs | cream, wood1 |
| Club | Circular top on a turned pedestal | wood_dark, brass |
| Velvet | Slatted shelf between two steel runners | wood2, iron |
| Pier | Four wide slats across pale piers | wood1, cream |
| Transit | Four slats and three raked back boards on steel legs | enamel, steel |

Homes at least 13 m wide keep the long two-tier table. Place the chair
46 cm beyond the end of the selected table when there is room. Check the
feet against the rug and use the same dimensions for collision and display.
All three styles must fit the
same 184 × 62 cm street bay without moving the walking lane.

For a round pedestal, revolve an open radius/height profile with Scener
`lathe`. The two cubic Bézier segments in [tables.xml](../scener/tables.xml)
meet the straight stem with vertical tangents. Edit their control points once.
Both levels sample those same curves, with 28 meridians nearby and 12 at
distance. Start the role with `turnedSmooth` as in `brass_turnedSmoothStem`. Keep the
exported normals across ring and UV cuts and use one AO probe on either
side of the wrap seam at the same position. Caps retain hard edges.
Use the `turned` role for stepped hardware. Inspect the foot in
`Harbor-Pedestal-Club.png` and check for bands in both meshes.

For slat AO, identify the long side faces in the board cross section.
A fixed world-axis cutoff missed the 11° backrest and left bright slots.
Sample the middle of the narrow walls in the actual tilted frame at
both levels. The outer wall of the table rack also receives shade from
the top. Compare it to the inner edges of that same rack.

### Beach parasols

The [Scener library](../scener/parasols.xml) defines a mast, a draped roof
and a hanging hem. The [near](../scener/prefabs/coast/parasol.blk) and
[far](../scener/prefabs/coast/parasol-far.blk) presets keep the same 3.32 m
span, 2.49 m peak and pole anchor. The mast meets the first sloped span
of each roof. The 12-panel version has an intermediate ring and the
8-panel version goes straight to the rim. Review both from above and below.

The local PC reference 642 has 40 cloth triangles and 32 base and pole
triangles, two material sections and prelit vertices. Its IDE draw distance
is 30. The original Harbor design uses 60 cloth and 12 mast triangles
nearby and 24 and 8 beyond 22 m. Each has two sections.

Run from games/harbor-district with Scener on the search path.

```sh
python3 -B ../../plugins/city/tools/props/pack_parasol.py
python3 -B ../../plugins/city/tools/props/pack_parasol.py --check
```

The [cooker](pack_parasol.py) exports both levels and shares the prop
visibility bake and HPR5 writer. The runtime model uses `data/coast/canvas.jpg`,
a 256 × 256 crop of [Fabric Pattern 07](https://polyhaven.com/a/fabric_pattern_07)
by Rob Tuytel under the [Poly Haven CC0 license](https://polyhaven.com/license).

### Beach loungers

The [beach module](../scener/beach.xml) frames a red or blue checked parasol
with two blue loungers. From the tideline, the raised back and cream pillow
identify the seat. The [low](../scener/prefabs/furniture/lounger.blk) and
[raised](../scener/prefabs/furniture/loungerRaised.blk) poses share their
66 × 196 cm oak frames, with the back pad at 10° or 41°. Each support
reaches the pad at its chosen angle. The distant models retain the angle,
pillow, open underside and two runners, combining the feet at each end.
Both levels reuse wood2, fabric and cream. The two models add 46,400 mesh
bytes and no textures. The reference lounger 1255 has 232 triangles.

### Picnic tables and life rings

See the [table prefab](../scener/prefabs/furniture/picnicTable.blk). The 1.92 m table and its two 45 cm seats share an enamel
frame. Skew the two legs of each trestle so both ends stay horizontal.
Keep those ends for the AO bake and omit their buried faces in the final
mesh. At distance one board closes the 2 cm gap in the top. Each group
costs 564 / 372 triangles across six sections. The reference table 1281
has 152 triangles with an integral shade. Harbor spends 104 triangles on
the furniture surfaces and another 84 on vertex visibility nearby.

The [life ring](../scener/prefabs/street/lifeRing.blk) has a vertical post. Four cream sleeves
follow the red tube. Preserve the 47 cm opening when reducing the sweep
from twelve segments to eight. Reference prop 1461 has 144 triangles.
The two meshes in the [waterfront library](../scener/waterfront.xml) add
33,624 bytes and reuse oak, enamel, red and cream.

### Build the litter bins

The [shared basket](../scener/bins.xml) uses a continuous eight-sided
wall that turns down to a floor 20 cm above the pavement. The metal rim
joins the shell at 68 cm and finishes at 74 cm. Keep the two matching
rings at radii 18.5 and 26.2 cm so the mouth stays open across detail
levels. The [street bin](../scener/prefabs/street/bin.blk) adds a rain
hood on two stays. The pier bin keeps its exposed wood and open top.

Wrap four repeats of the 64² slat tile around the outside of each
`turnedStaves` wall. Each flat shows two boards. Keep the joints at the
corners aligned through the base taper and across both detail levels.
The liner, metal rim and hood retain their plain finishes. Both shadow
paths use the same shell as the visible model.

The packed mesh check verifies rim seams, board alignment, exterior
brightness, ground contact, dimensions and liner visibility. The rain
hood should shade the floor more than the open pier model.

## Automatic UV layout

Use the primitive's metric net. Fold a box along its edges and keep both
triangles of each panel connected. The importer joins matching position and
UV edges across hard normals. Revolved parts use ring lengths, profile
distances and planar poles. Curved cushion shells and lamp elbows go to
xatlas for automatic charting. Recover their metric UVs before applying
the same repeat scale as the primitives. Pack the two print sheets with
xatlas and three texels of margin. The [bridge](unwrap_props.cpp) uses
[upstream f700c77](https://github.com/jpcy/xatlas/tree/f700c7790aaa030e794b52ba7791a05c085faf0c/source/xatlas)
under the [MIT license](../third-party/xatlas/LICENSE). Preserve the notices.

### Shared coloured materials

Use [wood.xml](../scener/wood.xml) to define the finish once. Include the
library in each prefab and expand the matching material macro in its scope.
Keep the part prefix and material paired. The baker rejects conflicting base
colours for a shared finish. Extend the material list in [prop_bake.py](prop_bake.py)
and the renderer together, preserving the existing slot order.

| Part prefix | Scener material | Repeating RGB tile | Example |
|---|---|---|---|
| `walnut_` | `wood_walnut` | `wood1.jpg` | Uprights and door insets |
| `oak_` | `wood_light` | `wood2.jpg` | Shelves, tabletop and bench slats |
| `ebony_` | `wood_dark` | `wood_dark.jpg` | Back panel, plinth and sofa feet |

In [the baker](bake_props.cpp), mix different RGB values for heartwood,
pale fibres and pores. Vary ring spacing and waviness by finish. A constant
tint over a grayscale drawing would give every fibre the same colour ratio.
Use periodic noise so the texture repeats across both borders. Align U
with the long axis and offset the entire UV net by board height and depth.
Adjacent slats then sample different parts of the same tile. Door copies in
one row still match. Keep AO out of all diffuse maps.

| Other prefixes | Tile | Edge in texels |
|---|---|---:|
| `velvet_` | fabric | 256 |
| `jacquard_`, `oxblood_` | jacquard, leather | 128 |
| `iron_`, `steel_` or `silver_`, `enamel_` or `slat_` | iron, steel, enamel | 128 |
| `red_`, `blue_`, `gold_`, `coating_` | same as prefix | 128 |
| `black_` or `dark_`, `brass_`, `cream_`, `glass_`, `post_` | black, brass, cream, glass, post | 64 |
| Exterior of `enamel_turnedStaves`, `walnut_turnedStaves` | enamelSlats, walnutSlats | 64 |

Copy the exact RGB definition of an existing finish. Check `SLOTS` in
[prop_geometry.py](prop_geometry.py) and `surface` in [prop_bake.py](prop_bake.py)
together. A recognised prefix alone does not guarantee a runtime tile.
For a genuinely new material, add its slot to `MATERIALS` and the `names` table in
[StreetPropRenderer.m](../../render/StreetPropRenderer.m) with the same index, implement its colour and periodic detail in
[bake_props.cpp](bake_props.cpp) and check size, seams and mip filtering.
Changing an existing slot number reinterprets every mesh using that index.

The kit also uses separate cloth, leather, metal, paint and other small
finishes. Use a tile for recurring grain, scratches and general wear.
An isolated chip or logo attached to a particular corner needs unique UVs.
Convex edge wear on the printed boxes is baked with the graphic. Shared tiles
cannot preserve unique edge marks or individual cushion stitching.

### Keep the texel size consistent

Target 160 texels per metre across both levels, including printed faces.
Measure each UV edge in pixels using both image dimensions and divide
by its physical length. A 50 cm edge spans about 80 pixels. A 128² tile
repeats every 80 cm and a 64² tile every 40 cm. The blue sofa and chair share a 256²
`fabric.jpg` repeating every 1.6 m. Preserve the thread pitch as the
repeat grows by increasing the weave frequency. Use repeat addressing and
allow UVs beyond the unit square. No triangles are needed at wrap boundaries.

For print, reuse matching nets across placements and levels. The packer
compares part identity, local UVs, ink coordinates and finish. Keep page
edges with their binding. Preserve the local print frame through rotation.
Try smaller power-of-two bounds by moving or quarter-turning complete padded
charts. Reject oversized sheets. Never enlarge one label by shrinking the
rest of the model. The printed sheets clamp at their borders. The current
cooker allows either book bindings or sign designs in a given mesh.
An identical ordered label list is required at both levels. The current
tests expect 256² for each print sheet. A rectangular pack needs matching
checks for both axes before shipping.

At this density, doubling the edge from 128 to 256 doubles the physical
repeat length and costs four times the texels. Add space only when a
longer pattern eliminates visible repetition or a new design needs it.
Try a whole-chart rotation or offset and reuse existing bindings first.
Measure tile area once per shared image, material sections per visible
mesh and triangles per instance. JPEG bytes measure download size only.

## Bake wear and occlusion separately

Every physical copy, including each door and its handle, remains in the
occluder hierarchy for its level. Share paint across meshes and store a
single independent visibility value at each vertex.

All kit props stand upright on an opaque floor. Trace 192 deterministic
cosine-weighted directions per vertex against the entire assembly. Any
downward direction hits the floor at any height. Include its weight in
the denominator and give it zero visibility. Skip the intersection test
for these rays. Upper rays stop at the first blocker without a distance
cutoff. Fully hidden faces receive zero.

For a broad overhead source, weight both hemispheres by
`0.2 + 0.8 * direction.y²`. This is directional visibility. It makes
grazing light weaker than light from overhead. The models assume no floor
bounce. Use a different receiver model for suspended or tumbling objects.
A contact shadow on the rug or street is independent of the prop's vertex
colours. It cannot shade the pedestal.

Every cook checks the tracer against horizontal disks at 25 cm and 2 m.
When the disk radius equals its height above an upward probe, the visible
fraction should be 1/3. Open upward, vertical and downward probes should
return 255, about 128 and 0 respectively. Compare `Harbor-Pedestal-Club.png`
with `Harbor-Pedestal-Club-NoAO.png` and inspect the same assembly in the
Maris lobby. Check the brass rim, narrow neck and base independently.

Smooth UV splits share probe positions. The renderer interpolates visibility
between vertices. A single quad cannot capture the back of a shelf or the middle of a recess.
Add samples to the receiving boards in `samples` and match their thin edges.
On shelf tops, the back panel and dividers, compare interpolated visibility
at edge midpoints against fresh rays. Split edges that miss by more than
14/255 at either level. Stop after two passes or at 10 cm (13 cm at
distance). Keep the receiving grid on the shelves and back panel at both
levels. A 40/255 threshold missed the shadow behind the distant books.
Other broad flat faces get one adaptive pass above 22 cm nearby and
36 cm at distance, with thresholds of 24/255 and 40/255 respectively. Exclude soft
upholstery and freeform shells. The threshold is a refinement trigger,
not a bound on the final error. Subdivide adjacent triangles along the same edge and
keep the UVs on each side. Check covered and clear parts of the same board,
including behind the books, in both meshes. A dark material alone cannot
pass these checks. This captures static self-occlusion within one
assembled model. Moving the whole model to another room does not rebake it.

Long narrow slot walls need visibility samples inside the face. The four
open corners can see the sky even when a neighbouring board blocks most
rays halfway through the slot. For each X-aligned slat, `slat_samples`
inserts a centre line between two probes inset one plank thickness from
the ends. Preserve the original rim and its hard normals. Trace against the
whole assembly. The geometry test interpolates visibility halfway through
each of the twelve interior faces at three positions and compares it with
the front of the seat or top of the back. Compare `Harbor-Bench-Slats.png`
and `Harbor-Bench-Slats-NoAO.png` with the same camera.

Compare `Harbor-Apartment-Bookcase.png` with `Harbor-Apartment-Bookcase-NoAO.png`.
Only the vertex colours change. Repeat with the sofa. Check the office, lobby,
and city street views at both distances. The [data checks](../../tests/check-prop-bakes.py)
verify connected UVs, shared doors with independent shading, shelf depth,
book covers, print and the cabinet's edge density on both meshes.

## Printed text on models

Use a real font wherever ink, foil or paint forms letters on a model.
Keep the wording in the prefab and font choices in the cooker so a rebuild
reproduces the print. Keep localized interface text in the UI system.

1. **Measure the packed surface.** Identify the baseline and the top of
   the lettering in local coordinates. Measure their spans in texels after
   packing. Leave room for the cover edges, trim and filtering. Work inside
   the existing UV island and atlas budget.
2. **Fit the words.** Choose a typeface and weight that suit the object.
   Render the full string with FreeType using Pillow's `ImageFont.truetype`
   and `font.getmask(text, mode="L")`. Check the mask width and height.
   If it overflows, try a smaller font size or shorter wording. Never
   stretch a 3 × 5 alphabet, scale glyphs independently or substitute
   improvised marks when the font is missing.
3. **Bake at native size.** Sample one mask pixel per atlas texel along the
   two print axes. Use the grayscale coverage to blend ink with the surface
   before applying wear. A rotated chart or a book
   laid flat should carry the type with it. Check the reading direction
   from the visible side of the mesh.
4. **Inspect the shipped result.** Check the compressed texture and a
   close-up in the renderer for clipping, mirrored words and blurred strokes.
   Check at gameplay distance and through the LOD switch. When the print
   no longer fits, keep the binding colour and trim and omit the lettering.
   Ship the baked texture without the font files.

### Printed panels

Use an upright box with an unrotated +Z face in the prefab. The names
`ivory_news_HARBOR`, `cream_phone_PHONE`, `post_stop_12` and `dark_dial`
select an original printed design. The stop also prints on −Z with its own
reading direction. Keep the ordered set of designs and titles identical in
both LODs. A mandatory title that cannot fit fails the bake. The decorative
column rules on the newspaper represent dense print at distance.

### Bookcase example

Define a limited palette of reusable [bindings](../scener/bindings.xml).
The [shelf layout](../scener/prefabs/furniture/books.blk) places 46 copies of
eight colours. Vary order, depth, lean and stacks. Reuse the same definition
for a given colour. A different title or a scaled copy can force an extra
island. Keep a single font mask per binding and let vertex AO vary per copy.
The 256 × 256 `books.jpg` holds eight complete book nets.
Timber and handles use separate repeating materials. Adding another placement of a binding costs no atlas space.

Each book is one closed box with eight
corners and twelve triangles. Put the spine on local +Z, then rotate the box
for a stack or a leaning book. The importer uses the metric Scener UVs before placement rounding and
unrolls back cover, spine, front cover and fore edge as one strip. Attach
the top and bottom page faces to the cover so both hinges stay continuous
and the net stays compact. Both meshes share all eight nets.

`type_labels` measures each packed spine before rasterizing Georgia Bold or
Arial Bold at 11 down to 5 pixels. Fit within 75% of the width and 52% of
the length. If the words cannot fit, keep the decorative
binding. Inspect `Harbor-Apartment-Bookcase-Titles.png` after edits.

## Connect a new prop

1. Add `<id>.blk` and `<id>-far.blk` under one prefab category. Register
   the ID once in `FURNITURE` or `STREET` in [prop_geometry.py](prop_geometry.py).
   The category selects the source directory. A bench can be used indoors
   and outdoors from one file. Only `stop` currently has one level.
2. Run the [generation commands](#generate-the-kit) with the new files,
   checking both in Scener. The cooker rejects a far mesh that costs as
   much as its near mesh. Review the audit against the [kit](#cooked-kit).
   A high median density can hide stretched thin faces. Inspect edge
   lengths in both directions as well as the percentiles.
3. Add a fixture kind to [CityMap](../../src/CityMap.m), registration to
   [the street survey](../city/streets/network.py), and the corresponding model and
   material IDs to [the exporter](pack_street_props.py) and [renderer](../../render/StreetPropRenderer.m).
   Check collision extents, orientation and room for pedestrians.
4. Add a focused baked-data check in [check-prop-bakes.py](../../tests/check-prop-bakes.py)
   and placement coverage in [DistrictTests](../../../../games/harbor-district/tests/DistrictTests.m)
   or [the interior checks](../../../../games/harbor-district/tests/GlassTests.m). Compare an exposed
   and a sheltered sample of the same material in both meshes. Check the
   busiest placement and a second site in [StreetPropsReview](../../tests/StreetPropsReview.m)
   with near and forced far views from the same camera. Compare AO on/off
   if a recess, underside or gap is involved.
6. Run `bash tests/check.sh` here and `./tools/run-unit-checks.sh` at the
   repository root. Compare the built bundle's `games/harbor-district/data/street-props`
   file names and bytes with the cooked directory. The cooker writes its
   current outputs in place. Check for obsolete files after a rename and
   verify all consumers before removing them.

## Focused neighborhood decoration workflow

The district decoration catalog is
[`data/street-props/decorations.json`](../../../../games/harbor-district/data/street-props/decorations.json).
Each row supplies a stable ID, model name, metric footprint and height,
and optional component collision volumes. Add the row once, then author
`prefabs/street/<name>.blk` and `<name>-far.blk` in centimetres
(Y up, +Z front). Use the existing Scener furniture/fixture primitives,
modifier stacks and tiled material slots. Shared assemblies such as the
bistro seats, pallets, gate arm, lifeguard chair and rinse station are
editable definitions in [outdoor.xml](../scener/outdoor.xml).

From the repository root:

```sh
python3 -B plugins/city/tools/props/pack_street_props.py --focused
python3 -B plugins/city/tools/props/pack_street_props.py --focused --check
# A single changed model can be rebuilt/rechecked without touching others.
python3 -B plugins/city/tools/props/pack_street_props.py --focused cafeSet
python3 -B plugins/city/tests/check-prop-bakes.py
```

The focused list is derived in catalog order; existing base kit models
(such as `utility`) retain their original cooked geometry. The packer
uses the installed Scener's strict scene validation and actual OBJ
export, the original primitive UV chart pipeline and ray visibility
bake, then writes only the selected HPR5 near/far meshes. It rejects a
new printed atlas or unshipped material slot and a far model that
increases the triangle count or changes the footprint/height by more
than 2.5 cm. It never writes a diffuse texture. This keeps the existing
shared tiled finishes and packed text sheets unchanged, and the check
mode reproduces the new meshes byte-for-byte.

The first focused batch includes 17 additional meshes for residential,
park, commercial, working-yard and recreational beach settings, totaling
660,880 bytes. The existing `utility.hprop` and `coating.jpg` were
moved byte-for-byte from art to runtime, not duplicated. Near/far budgets:

| Model | Near / far triangles |
|---|---:|
| estateGate | 632 / 300 |
| estateFence | 768 / 318 |
| yardMailbox | 224 / 120 |
| stonePlanter | 124 / 98 |
| utilityPole | 776 / 212 |
| refuseBags | 372 / 144 |
| tirePile | 648 / 336 |
| clothesline | 282 / 132 |
| parkSwing | 324 / 220 |
| parkFountain | 832 / 380 |
| cafeSet | 400 / 256 |
| palletStack | 516 / 220 |
| bikeRack | 168 / 114 |
| parkingBarrier | 234 / 168 |
| barrelCluster | 1098 / 432 |
| beachShower | 362 / 114 |
| lifeguardStand | 492 / 374 |

For flexible tapered surfaces the opt-in Scener part role
`turnedSmoothMetric…` retains smooth normals while measuring the
width of **each** ring instead of stretching it to the first ring in a
strip. This fixes texture density on the new refuse sacks and tyres
without altering the original street-kit lathe UV convention or its
textures. Both LODs pass the same texel density and vertex AO checks
as the original fixture kit.

### Refuse collection and household bins

Shared [waste assemblies](../scener/waste.xml) supply three near/far
pairs. The commercial containers retain tapered bodies, four solid
casters and fork sleeves. Close models have twin lids and recessed-looking
sleeve openings. The distant models use one lid across the full width.
The blue container carries three flat arrows on the front at close range.
The domestic bin keeps a handle and rear wheels at both distances.

| Model | Footprint (m) | Height (m) | Near / far triangles | HPR5 bytes |
|---|---:|---:|---:|---:|
| dumpster | 1.98 × 1.02 | 1.276 | 184 / 114 | 19,120 |
| recycleDumpster | 1.98 × 1.02 | 1.276 | 193 / 114 | 19,676 |
| wheelieBin | 0.660 × 0.790 | 1.025 | 116 / 86 | 11,628 |

These three meshes use 50,424 bytes and **zero new texture bytes**. Their
materials bind shared CC0 steel photographs (`photo_corrugated` from the
facade library and Poly Haven's `metal_plate_02`), with paint multiplication
and real-world UV scaling in StreetPropRenderer. Neither baked procedural
paint textures nor external game art are needed for them. The caster/lid
hardware uses the same worn-metal photo. The household bin uses that smooth
photograph for subtle matte shell grain instead of ribbed metal; the source
is a steel photograph, not a plastic scan. The mesh contains its own vertex visibility bake, as with the other
Scener props.

The [waste furnishing policy](../city/decorations.py) uses a separate seed and
fits each surveyed footprint to its service context: shared dumpsters and
recycling pairs use hard ground in commercial/industrial side or rear yards
with an unobstructed nearby truck approach; domestic bins use their own
parcel's side/rear service space. Port yards get collection sites. All retain
the normal solid-rotation and spacing checks, leaving road lanes, sidewalk
circulation, entrances, garage approaches and mission locations clear.

```sh
python3 -B plugins/city/tools/props/pack_street_props.py --focused dumpster recycleDumpster wheelieBin --check
python3 -B plugins/city/tests/check-prop-bakes.py
```

## Runtime contract

[StreetPropRenderer](../../render/StreetPropRenderer.m) reads the HPR5 tag
and one or two mesh blocks. Each starts with little-endian UInt32 vertex and
section counts, then a pair of UInt32 values per section for material slot
and index count. Follow with eight Float32 values per vertex (position,
normal, UV), concatenated UInt16 triangle indices in section order, one
linear visibility byte per vertex and padding to four bytes. Expand the byte
to `(ao/255, ao/255, ao/255, 1)` in the SceneKit colour source. All placements
and levels reference one shared material per slot. Each distinct slot on
one mesh needs its own geometry element. Check the number of elements and
profile actual frame cost before increasing the palette.

Street meshes switch detail at 22 m. Fixture nodes are streamed only in the
nearby cells. Compare locations at both distances and check the collision
half extents in the fixture’s own frame.

## Failure patterns and how to diagnose them

Work from the shipped file backwards. A clean prefab can still have a broken
export, poor packing, missing occlusion or a stale copy in the app.

| Symptom | Cause and prevention | Check |
|---|---|---|
| A rigid prop looks lumpy or has noisy edges | Use measured boxes, profiles and fillets for hard surfaces. Reserve sculpted rings for cushions. | Compare silhouettes and contact points at both distances. |
| Bright flashes along seams | Two coplanar faces compete for depth. Give the joint a physical owner and trim the hidden surface. | Inspect the table foot, bin rim and phone hood at a grazing angle. |
| Individual triangles or end caps get islands | The exporter omitted metric UVs, merged objects, or split hard normals. Preserve object names and join matching position **and** UV edges. | Run Scener checks, then check connected charts before reuse and on disk. A disconnected cap needs a new net. |
| A rotated copy consumes a second allocation | Reconstructing dimensions from rounded world positions changes the signature. Use local metric UVs, stable names and consistent winding. | Compare every panel of the flat, leaning and upright book, including pages. |
| Reversed words or wrong grain | Mirroring a whole decorated part also mirrors the ink. Share an unmarked finish, orient the printed frame in local space and inspect both sides. | Read the stop number from both approaches. Check the desk drawers along their grain. |
| Blurry frame next to sharp spines | Per-title allocations crowded the timber out even on a 512² sheet. Use eight bindings, reuse doors and sample grain in metres. | Check both physical axes of a rectangular sheet. Measure all cabinet edges and the area-weighted distribution for both levels. |
| The atlas grows when adding a copy or LOD | One-off colours, labels or names change the reuse key. Repeat the prefab and give only deliberate variations a new identity. | Compare unique charts, UV coverage, sheet area and JPEG bytes separately. Check aliased parts still have individual AO. |
| An almost empty half of a sheet ships | A square bound follows the longest strip. Try a rectangular layout with intact charts, quarter turns and gutters. | Compare allocated texels at the same density. Thin strips and curved elbows need padding even if the fill rate is low. |
| Lines on paper add hundreds of triangles | Thin boxes were used as ink. Bake the page layout on its panel. Keep geometry for the frame, handle and actual buttons. | Inspect the outline, printed surface and triangle counts across the LOD transition. |
| Large blocky or clipped lettering | A tiny bitmap was stretched or measured before packing. Fit real type at native size, shorten required signs and omit optional titles that cannot fit. | Sample the compressed JPEG and inspect the actual panel in the renderer. |
| Every handle has the same shadow | Baking occlusion into shared paint duplicates the first instance's surroundings. Share finish only. Trace the entire physical assembly separately at each level. | Equal UVs on six doors must permit distinct visibility values. |
| All vertex colours look white | Raw byte values were interpreted as floats outside the unit interval. Divide by 255 exactly once and use opaque alpha. | Check the SceneKit colour source and compare identical camera shots with AO on and off. |
| Bright underside above a dark floor shadow | A short contact radius lets downward rays escape. Block the lower hemisphere at every height and retain its weight. | Test the tracer against disk and floor controls. Check the underside and exposed top at both detail levels. |
| Shelf backs glow or the desktop ignores its monitor | The corner values interpolate across a hidden contact. More rays at the corners cannot recover a missing sample. Subdivide the receiver using fresh midpoint traces. | Compare the lip and rear of one board, the wall behind books, and the exposed and covered desktop at both distances. |
| Diagonal shadow across a flat cushion | A triangle fan from a hidden corner interpolates the backrest shadow over the seat. Fan the boundary around a traced centre while preserving the original UVs at the rim. | Check an exposed probe on each seat and inspect both levels. |
| Dark triangles on a rounded cushion | Moving a probe toward its neighbours put it under the surface. Project the inset onto the tangent plane, limit it to 4 mm and start rays 1.2 mm along the normal. | Test the exposed cushion centres. Inspect the unlit colour pass before changing the fabric. |
| Cracks or a lighting seam after a split | A T-junction or a UV seam got a different probe. Partition adjoining edges together and keep each side's own UVs and hard normal. | Check the thin shelf ends, islands, normals and shared smooth positions. |
| A fix vanishes in another room or at distance | A stale resource, second builder, old HPR version or alternate LOD survived. Rebuild all consumers and package the matching mesh and JPEG together. | Check two placements and both distances. Compare all 51 packaged files with the cooked directory. |

## What the San Andreas texture sheets show

The [Prineside catalogue on SOLS](https://solsroleplay.com/dev/gtasa_samp_game_texture/)
groups images by RenderWare texture dictionary (TXD). A dictionary can contain
several images. Its listings show image dimensions and associated models.
They do not establish which UVs overlap, how the game shades instances or
whether identically named entries share GPU memory. Use these examples for
layout decisions only. All Harbor artwork here is authored in this kit.

| Reference | Visible arrangement | Harbor application |
|---|---|---|
| [Newspaper vending box](https://solsroleplay.com/dev/gtasa_samp_game_texture/view/dynnewstnd2/) | Model 1293 has a single 128² image with red paint, paper, hardware and a price panel. | Budget a patch of the box for the printed page. Retain the protruding hardware. |
| [Signs and meters](https://solsroleplay.com/dev/gtasa_samp_game_texture/view/signs/) | The 64² bus-stop graphic, schedule and post are separate entries. A 128² meter image places the dial next to casing details. | Put graphics on the panel in its own local frame. Keep the support independent of the graphic. |
| [Seating](https://solsroleplay.com/dev/gtasa_samp_game_texture/view/cj_sofa/) | Ten entries serve 22 listed models. Small fabric samples sit alongside 256² leather panels with visible borders. | Reuse plain cloth where possible. Keep a custom island when seams or folds follow a particular cushion. |
| [Tables](https://solsroleplay.com/dev/gtasa_samp_game_texture/view/cj_tables/) and [furniture](https://solsroleplay.com/dev/gtasa_samp_game_texture/view/cj_furniture/) | The table dictionary lists 15 images for 47 models. Wood and metal samples recur in furniture sets including shelving. | Reuse one colour tile across multiple props and track material sections. |
| [Picnic table](https://solsroleplay.com/dev/gtasa_samp_game_texture/view/benches/) and [crates](https://solsroleplay.com/dev/gtasa_samp_game_texture/view/crates/) | Planks have dedicated squares. The crate set shows plain and marked 128² faces. | Repeat one plain slat and allocate unique ink only for a marked variant. |

Local PC edition model and texture metadata give a second check on the
catalogue. In `gta_int.img`, `LOW_SINGLE_3` (1769) uses 164 triangles of
`CJ_FAB4` and 94 of `CJ_LIGHTWOOD`, both 128². `LOW_COUCH_3` shares them.
`med_bookshelf` (1742) combines `CJ_WOOD1` (256²), `CJ_BOOKS` (128²)
and `CJ_TARTAN`. The outdoor `parkbench1` (1280) instead repeats
`telepole128` and uses `metal3_128`. Sharing the same oak across indoor and
outdoor pieces is a Harbor choice. No reference pixels or meshes are needed
by the cooker.

## Cooked kit

For the original 16 props, switching from per-model images to shared
coloured tiles reduced the packaged size from 1,479,055 to 962,455 bytes.
Adding five seating models costs 208,868 mesh bytes and one 18,758-byte
jacquard JPEG. Three tables and two benches add 188,440 mesh bytes
and reuse existing images. The complete kit uses 12 tiles at 128², seven at 64²,
one 256² fabric tile and two 256² print sheets. That is 421,888 texels,
207,895 JPEG bytes and 1,323,460 mesh bytes, or 1,531,355 bytes combined.
One copy of each prop totals 122 material sections up close and 109 at
distance. These are asset counts. Measure GPU costs separately.

Run `python3 -B ../../plugins/city/tests/check-prop-bakes.py --audit` for current measurements.
UV coverage integrates the union of both levels at two scanlines per pixel
excluding gutters. Books use 55.1% (8 nets for 92 placements across both
levels) and signs 38.1% (4 nets for 7 placements). Repeating tiles have no
atlas gutters. Density percentiles use the square root of the pixel-to-world
triangle area ratio weighted by physical area. The stop uses one mesh.

| Prop | Near tris | Far tris | Sections near / far | Near px/m P05 / median / P95 |
|---|---:|---:|---:|---:|
| armchair | 540 | 188 | 2 / 2 | 160/160/169 |
| bench | 802 | 334 | 3 / 2 | 160/160/160 |
| bin | 192 | 160 | 3 / 3 | 138/160/182 |
| booth | 1082 | 304 | 6 / 6 | 160/160/169 |
| cabinet | 3292 | 2352 | 5 / 4 | 160/160/161 |
| clubChair | 834 | 188 | 2 / 2 | 160/160/169 |
| clubSofa | 1152 | 254 | 2 / 2 | 160/160/169 |
| counter | 694 | 64 | 4 / 4 | 160/160/160 |
| crate | 482 | 242 | 3 / 2 | 160/160/160 |
| desk | 646 | 258 | 9 / 6 | 160/160/160 |
| hydrant | 240 | 84 | 3 / 2 | 151/167/192 |
| lamp | 200 | 80 | 2 / 2 | 146/160/178 |
| lampAcorn | 168 | 92 | 2 / 2 | 136/160/185 |
| lampBox | 112 | 76 | 3 / 3 | 146/160/178 |
| lampCobra | 184 | 120 | 3 / 3 | 146/160/180 |
| lampColonial | 216 | 92 | 2 / 2 | 129/160/185 |
| lampEnclosed | 184 | 120 | 3 / 3 | 146/160/178 |
| lampFlat | 184 | 120 | 3 / 3 | 146/160/178 |
| lampFlood | 110 | 74 | 3 / 3 | 146/160/178 |
| lampModern | 132 | 80 | 2 / 2 | 143/160/185 |
| lampVertical | 144 | 92 | 2 / 2 | 143/160/185 |
| lifeRing | 182 | 142 | 2 / 2 | 145/160/185 |
| loungeChair | 566 | 192 | 2 / 2 | 160/160/169 |
| loungeSofa | 956 | 288 | 2 / 2 | 160/160/169 |
| lounger | 224 | 130 | 3 / 3 | 160/160/160 |
| loungerRaised | 224 | 136 | 3 / 3 | 160/160/160 |
| meter | 144 | 72 | 4 / 3 | 142/160/174 |
| news | 152 | 112 | 5 / 4 | 160/160/161 |
| ovalTable | 624 | 184 | 2 / 2 | 160/160/160 |
| phone | 320 | 190 | 5 / 5 | 160/160/160 |
| picnicTable | 188 | 124 | 2 / 2 | 160/160/160 |
| pierBench | 340 | 152 | 2 / 2 | 160/160/160 |
| pierBin | 128 | 112 | 3 / 3 | 159/160/182 |
| sledTable | 296 | 244 | 2 / 2 | 160/160/160 |
| sofa | 920 | 440 | 2 / 2 | 159/160/166 |
| stop | 68 | 68 | 2 / 2 | 160/160/161 |
| table | 428 | 90 | 4 / 3 | 160/160/160 |
| transitBench | 638 | 292 | 2 / 2 | 160/160/160 |
| tulipTable | 1018 | 342 | 2 / 2 | 160/160/172 |
| utility | 362 | 84 | 6 / 3 | 160/160/160 |

## Public-space activity clusters (#61)

[public-space.xml](../scener/public-space.xml) defines eight original near/far
assemblies. The source and runtime HPR5 assets share the existing physical
UV and visibility bake, with stable IDs 21–28 in `decorations.json`. The
runtime binds approved CC0 photos already shipped by the city: `metal_plate_02`
(worn painted metal), `photo_concrete` (mineral feet), `bungalow-siding` and
`painted-weatherboard` (wood), and `coast/canvas.jpg` (the cart canopy). Colour
variants share image contents; no new diffuse files or copied GTA assets.

| Assembly | Size (approximately) | Triangles near/far | HPR5 bytes |
|---|---:|---:|---:|
| `parkSlide` | 1.01 × 3.27 × 1.99 m | 576 / 404 | 61,820 |
| `parkRoundabout` | 1.58 × 1.58 × 0.77 m | 404 / 308 | 30,692 |
| `parkPergola` | 3.32 × 2.82 × 2.62 m | 900 / 408 | 74,988 |
| `beachChanging` | 2.88 × 1.74 × 2.40 m | 536 / 270 | 51,992 |
| `beachNet` | 8.84 × 0.21 × 2.43 m | 256 / 182 | 25,668 |
| `dockForklift` | 1.41 × 3.22 × 2.40 m | 1,090 / 724 | 97,512 |
| `dockFence` | 4.04 × 0.26 × 2.10 m | 400 / 276 | 43,660 |
| `vendorCart` | 2.08 × 1.09 × 2.14 m | 604 / 288 | 48,520 |

Total 434,852 bytes, including both LODs. Nets use intentionally two-sided
textured ribbon cords rather than an opaque mesh or alpha backdrop. The
`sheet` role projects each oriented planar side in metres; the `faceted`
role projects explicitly planar, connected custom faces (e.g. tapered gable
panels). These two declared geometry cases permit single-face metric charts;
all other detached or folded UV faces remain rejected. The pure geometry
kit audit verifies actual density, winding, connectivity and LODs. Near and
far share real supporting feet, deck, roof and outer silhouette.

[Public-space placement](../city/public_spaces.py) runs after the earlier
seeded furniture and waste passes. The old placements are not reshuffled.
It uses the actual terrain height field and the same occupied, public-road,
path, door, private driveway and transport reserve masks as previous props.
A playground set sits beside a real swing, a shaded seat beside a paved park
path, a vendor at a wide paved plaza/verified shop frontage with a 1.8 m
clear lane, and changing stalls beside existing waterfront leisure groups.
A volleyball net requires an unobstructed 9.8 × 17.6 m sand rectangle. The
rectangle is a placement reservation, not an invisible blocker. At working
yards, parked forklifts face nearby pallets at the apron edge and fence bays
form a three-section run without closing the yard entrance. No climbing,
volleyball or forklift vehicle interaction is authored yet.

Run the focused bake, the full kit audit, [`check-public-spaces.py`](../../tests/check-public-spaces.py)
through the same Python environment as the city cooker, and the native
`PublicSpaceReview` against the real map. After recooking, inspect actual
counts, materials, the street camera, and checked collision/access volumes.

The corrected 2 km production map mounts all eight public-space model types:
14 pergolas, 12 slides, 11 roundabouts, 5 changing cabins, 3 nets, 6 forklifts,
6 connected fence segments and 12 vendor carts. `PublicSpaceReview --validate-map`
compares the real mounted model IDs, fixture positions and ground, with a
maximum 2 mm base-height error in this map. `StreetPropsReview` validates all
29 registered decoration types, 2,093 placements, 2,664 rotated colliding
solids, all 1,336 public entrances and 16 garage approaches. The public-space
photo materials use the shared architecture 256 px decoded tiles, including
the 512 px source metal image. The pale metal override is cached once per
asset root for both the vendor cabinet and volleyball tape.
