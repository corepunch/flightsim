# Street and interior furnishings

Mercer has an authored transit stop and delivery cluster. Other blocks share a
curb layout in [HarborStreetFurnishing](../Swift/DistrictDefinition.swift).
Lighting follows both street axes. Along the avenue, a bench faces the road
and its bin sits just beyond the seat. A payphone or newspaper box faces the
walking lane. Meters follow the shopping streets. Hydrants sit near corners,
outside the curves. A single placement list feeds the renderer and sectors.

The [San Andreas street catalog](https://citwiki.com/CITtools/Objects/category/street-things/)
and [dynamic object list](https://citwiki.com/CITtools/Objects/category/street-objects/)
are references for object roles and variety. No game meshes, textures or
placement coordinates were taken from them. Harbor triangle budgets are local
measurements. For another pass, consider traffic signals with vehicle behavior,
street-name signs, post boxes, a covered transit stop, and service alleys with
dumpsters and bagged refuse. Keep the primary walking line and sightlines clear.

## Generate the kit

All sixteen props use original geometry and procedural finishes from
[prop_geometry.py](prop_geometry.py). The exception to the photo rule is
limited to this kit. Other environment surfaces keep their own policies.

Use Python 3, Pillow and Xcode command line tools from Games/HarborDistrict.
Omit `--only` to rebuild every prop. The last command also runs the bake
checks before launching the offscreen renderer.

    python3 Tools/pack_street_props.py --only sofa cabinet
    python3 -B Tests/check-prop-bakes.py
    bash Tests/check-street-props-render.sh /path/to/review

The cooker compiles temporary C++17 tools and removes them on exit. Only
the packed meshes and JPEGs in Data/StreetProps ship. The [xatlas bridge](unwrap_props.cpp)
uses [upstream source at f700c77](https://github.com/jpcy/xatlas/tree/f700c7790aaa030e794b52ba7791a05c085faf0c/source/xatlas)
under the [MIT license](ThirdParty/xatlas/LICENSE). Keep the notices in the
source files when updating the library.

## Dimensions and finish

Model in metres with +Z toward the viewer and the feet at Y = 0. Use a
rounded footprint for the tabletop, a separate bevel for its edge and
a turned profile for cast fittings. Author the distant shape in the same
function. Preserve contact points, orientation and silhouette as small
details drop out. Never bend fixtures when curving a frontage.

## Automatic UV layout

Assign cuts while the generator still knows the shape. Each corner carries
a chart ID and local coordinates in metres. A hard normal or a triangle
diagonal alone should never create a UV seam.

- Open each rectangular box into one net. The long axis runs through four
  connected panels. Attach the end flaps to the wide face.
- Unroll rounded edges by cumulative distance around the rim and across
  its bevel. Split an oversized strip at the opposite corner when necessary.
  Keep flat caps separate.
- Cut a turned part at the back or underside. Carry arc length around the
  body and slant distance along the profile. Split large radius transitions
  to limit stretch. Put poles on planar islands.
- For a soft cushion, give each closed shell a separate negative ID.
  The [cooker](prop_bake.py) sends positions to xatlas for automatic chart
  growth and parameterization, including its [LSCM](https://brunolevy.github.io/papers/LSCM_SIGGRAPH_2002.pdf)
  solver for curved charts. The cloth seam is a separate surface coordinate.
  It can cross chart boundaries without changing the upholstery.

Pass the flattened cushions and the exact nets through the same xatlas
UV packing pass. Preserve corner order so split UVs keep the original normals
and finish. Keep both detail levels on one sheet per prop, with three texels
of padding. Aim for 128 pixels per metre. Allow 112 to fit a 256² sheet and
reduce density further only to fit the 512² limit. Distant charts use 32% of
near density. World tiles retain the district's fixed density.

The cooker checks winding, connectivity and chart identity across packing.
The bake check reads the shipped meshes, joins shared UV edges across hard
normals and rejects isolated triangles and quads. It compares both sofa
meshes with the generator and samples the actual bookcase JPEG at the front
and rear of the same shelf. Review the apartment, hotel and agency views
with the distant mesh forced at the same camera angle.

[Surface baking](bake_props.cpp) shades each chart in object space. Sample
wood along the board, vary the leather grain and use vertical streaks on
painted hardware. Mark convex creases for abrasion, excluding coplanar
diagonals and shallow cylinder facets. Smooth finishes such as handset
plastic and book covers do not chip like painted cast iron.

For each texel, trace 96 cosine-weighted rays against a triangle hierarchy.
Count nearby blockers fully through 60 cm and fade their contribution smoothly
to zero at 1.65 m. This lets the next shelf and the back panel shade a whole
bay. The floor contributes only within 42 cm. Take the stronger of the two
along each ray. Bake visibility once, keeping directional light and moving
shadows live. Check the cap lip, hose sockets, base bolts, sofa joints and
shelf corners. If wear crosses a flat panel diagonally, inspect the welded
edge normals. If distant details bleed, inspect chart padding.

## Printed text on models

Use a real font wherever ink, foil or paint forms letters on a model.
Keep the wording, font face and size choices in the cooker so a rebuild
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
   before applying wear and ambient visibility. A rotated chart or a book
   laid flat should carry the type with it. Check the reading direction
   from the visible side of the mesh.
4. **Inspect the shipped result.** Check the compressed texture and a
   close-up in the renderer for clipping, mirrored words and blurred strokes.
   Check at gameplay distance and through the LOD switch. When the print
   no longer fits, keep the binding colour and trim and omit the lettering.
   Ship the baked texture without the font files.

### Bookcase example

Use one closed box per book at both detail levels. Its eight corners make
twelve triangles. Keep the spine facing local +Z and rotate the whole box
for leaning copies and stacks. Hard normals on the six sides can share UV
edges even when they require separate vertices.

[The book generator](prop_geometry.py) unfolds all six sides into one net.
Run the main strip from back cover through spine and front cover to the
exposed page edge. Attach the top and bottom page faces to that edge.
This puts the long cut beside the pages and leaves both hinges continuous.
Pass that net to [xatlas](unwrap_props.cpp) for packing. Reserve automatic
chart generation for shapes such as the curved sofa cushions.

The cabinet uses a single 512 × 512 sheet for both levels. The visible spine
gets more space across its width than the mostly hidden covers. Each near
spine spans about 16 × 62 texels. [`type_labels`](prop_bake.py) tries the macOS
supplemental Georgia Bold or Arial Bold face at 11, 10 and 9 px until
the title fits a 37 × 10 texel area along the spine. [`Label::ink`](bake_props.cpp)
reads the resulting mask in the orientation of the packed strip.

After changing [the book list](prop_geometry.py), run the [kit commands](#generate-the-kit).
The [bake check](../Tests/check-prop-bakes.py) verifies each packed box,
its single island and both hinge edges at each level. It also checks
contrast inside each near title. Inspect
`Harbor-Apartment-Bookcase-Titles.png` and `Harbor-Office-Bookcase-Titles.png`
to verify the words themselves.

## Runtime contract

HPR3 contains one or two consecutive meshes. Each has little-endian UInt32
vertex and index counts, then eight Float32 values per vertex (position,
normal, UV), then UInt16 triangle indices. The two levels share a single
diffuse material. Meshes have no vertex tint or second AO multiplication.
Interiors switch at 18 m. Street meshes switch out at 24 m and back at 19 m,
and are culled beyond 105 m. A lamp has an extra luminous lens.

The floor plan owns furniture dimensions, orientation and collision.
Measure street half extents in world XZ after yaw, excluding overhead
fittings. Stacked crates get one floor contact. Only the bottom box blocks
movement. Check Mercer and the avenue at both distances, plus the apartment,
restaurant, hotel, office and bank after changing the kit.

## Cooked triangles per instance

| Prop | Near | Far | Sheet |
|---|---:|---:|---:|
| Sofa | 920 | 440 | 512² |
| Bench | 612 | 156 | 512² |
| Bin | 544 | 120 | 256² |
| Table | 420 | 84 | 512² |
| Cabinet | 748 | 516 | 512² |
| Desk | 572 | 132 | 512² |
| Counter | 636 | 48 | 512² |
| Booth | 968 | 192 | 512² |
| Hydrant | 708 | 82 | 256² |
| Phone | 716 | 156 | 512² |
| Lamp | 296 | 144 | 512² |
| Meter | 198 | 102 | 256² |
| Newspaper box | 396 | 72 | 512² |
| Bus stop | 144 | 144 | 256² |
| Utility box | 348 | 60 | 512² |
| Crate | 384 | 204 | 512² |
