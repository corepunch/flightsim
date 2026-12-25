# Original station fixture kit

Driftline uses independently editable low-poly authored model sources rather
than hundreds of decorative convex brushes. Twenty-three hero assemblies (cargo tug,
dock crane, pressure cassette, avionics pedestal, fitted receiving desk,
Freeport galley and dining, Helix clinical fixtures, Cinder furnace equipment and the Sluice filter separator) are editable
centimetre Scener `.blk` files in `scener/`:
named cast profiles, real lathes and smooth curved surfaces, purposeful open
trusses, braces, collars, boots, seals and independent emissive lenses.
The remaining supporting fixtures are independent Signal Breach-style
section/loft recipes in `station_props.py`.

To rebuild only the models/art:

    export SCENER_EXPORTER_PATH=/path/to/orion-ui/build/exporters
    python3 games/driftline/art/station_props.py --scener /path/to/orion-ui/build/bin/scener

Use the real Scener OBJ plugin; the verified canonical source revision is
`70defd25072dbd2c460cbb8379e2246b66f22523` in corepunch/orion-ui.
The normal map cooker deliberately does not regenerate the editable model art; it inserts the original cooked OBJ geometry as Quake III static model instances.
Verified headless canonical exporter output (original prefabs, zero checker
warnings/errors, repeated exports byte-identical) can also be supplied by
`--exports`, with SHA256SUMS + original check JSONs of the exact source run.

The Scener OBJ corner stream is read by the actual Harbor `prop_geometry`
functions, preserving hard/soft surfaces, measured circumferential chart nets,
and native CCW winding. Remove only true zero-area lathe pole triangles (the
canonical exporter repeats apex coordinates); validate the remaining UV triangles.
The exact Harbor C++ `bake_props.cpp` uses object-space finish, physical hard-edge
wear and 192 deterministic directional visibility rays. Hero paint receives
55–240 pixels/metre across one to three 512² sheets each, plus intentionally
mapped, hand-authored original instrument/printed overlays. The rest of the kit
uses the shared 128² periodic metal/repeat palette at 160 pixels/metre, shared
compact detail maps and a licensed Russo One OFL font for original tiny print. Eight independently drawn display charts distinguish
flight navigation, cargo, engineering, medical, contracts, receiving scan,
maintenance and a deck plan; the small instrument artwork is illustrative
UI, not a second live simulation or trade interface.
No commercial-game mesh, DDS, texture derivation or WIP material pack is used.

For the actual stationary fixtures, `station_static_models.py` inserts each
original local-space OBJ as its own q3map2 `misc_model`, retaining normal/UV
corners (the ordinary Q3 OBJ importer maps V to `1-sourceV`, the same as
the native independent `ObjLoader`). The genuine static triangles are part of the BSP, lit by the
compiler's vertex RGB and included in its direct and bounced shadow rays.
No second static SceneKit model, no per-prop probe softening, and no contact
card substitutes for those shadows. Q3 lighting replaces the source vertex
AO for these static meshes; the authored metal/paint texture remains. Only
the scanner status lens changes its dynamic emission, never its entire
housing. Movable cargo still uses the default parts/ObjLoader baker (explicit
normal, tangent, UV and opted-in XYZRGB linear color), the local BSP lightgrid
and its separate independent model/contact receiver. The old uncolored OBJ
contract is preserved for other games.

`station_dressing.py` has explicit station-local support assignments. The actual original collision volumes and all six room recipes stay intact.
Every station and the ship use four Q3 RGB radiosity bounces, including the
authored static model occluders and vertex illumination. All original door routes, gameplay terminals and ten ship inventory
slots remain unchanged. New accessories stand on actual worktops, shelves
or wall mounts rather than occupying player routes. Freeport keeps a real 23cm wash basin, open shelf supports, extraction hood,
chiller body, rear return opening and all practical area lights in the BSP.
The front cabinets, valve/faucet hardware, double oven doors and heat controls,
two stockpots, dish rack, meal and clean tray stacks are independent Scener
meshes. An eight-chart original appliance atlas maps distinct washable metal
panels, dark stove glass, cold-store identification and food-service labels.
Separate urns and mugs reuse the common kit. Twenty configured mounts sit on
actual floor/fixture/shelf supports; no decorative brush duplicate or changing
crew route or enlarging the established counter/booth collision envelope. The compiled oracle measures the open basin,
return slot, support footprints and all preserved practical apertures.

The dining furniture has its own editable Scener prefabs: a rounded layered
laminate table on a pressed metal support, shared two-seat bench with separate
sewn fabric pads, three-card crew notice and two-receptacle waste sorter. The
original table/seat gameplay solids become invisible Q3 SOLID clips; the real
visual triangles are constrained to the exact component unions and their
original deck contacts. There are twelve replaced furniture instances and two new actual mounts, with existing meal trays and other galley fittings
still supported on the real visible surface. The slate lower wall and slightly muted warm tabletop are authored albedo, not a global exposure or lamp dimming. The original dining and galley
work posts and their connecting paths are unchanged. A shared, original eight-
chart matte laminate, upholstery and printed notice/sorting atlas is separate
from the appliance atlas. Existing practicals and all public doorways remain
in the original positions.


The Helix infirmary has four reusable editable Scener prefabs: a formed
height-adjustable bed with separate sealed anatomical pads and end restraints,
a clinical gas/monitoring headwall, a fitted sterile sample preparation
cabinet, and a compact diagnostic monitor on the actual worktop. Two beds,
two headwalls and one cabinet retain the 18 original opaque brush component
volumes as invisible Q3 SOLID clips. Their actual visible corners stay inside
those old volumes. The genuine bright bedside panels and suspended exam
luminaire surfaces remain in the BSP and unchanged; the housings frame
rather than occlude them. A separate original eight-chart material atlas
uses muted clinical teal/ivory resin, sealed textile and role-specific print;
the diagnostic display reuses the distinct existing MED display. The
existing actual med-tech work posts and full routes are unchanged. The
clinical geometry oracle checks both actual worktop supports and all original
emitter interiors, so the patient props cannot hide the real light source.

The receiving desk adds a thin original
Scener metal facing, operator keys/instruments and bolted side guards on its
existing physical base and sloped operator surface. A compiled-BSP support
regression checks all five bearing surfaces and confirms no model triangle
occludes the original real amber practical. Native source and gameplay witness validate
production SceneKit geometry sources, material residency and station entry.

The public scenario gate names the exact approved per-station prop
populations. Its independent compiled oracle checks actual triangles clipped
at standing-person height against the original movement brushes, rather than a
loose rotated model bounding box. Small explicit local authorial dimensions
keep crate/FreightCase corners and airlock/scanner trim inside their existing
clips. Two previously embedded Drift prop origins now rest on their real
measured lift (+.08m) and freight pad (+.18m); collision boxes and XZ are unchanged.
All static model supports, dynamic cargo slot feet, mounted wall and table
supports, and every original crew-duty path are independently checked.

Current source model kit: 49 types, 30,790 actual triangles summed across unique
models; hero crane 1256, cargo loader 1224, pressure cassette 1308 and bridge
console 540, receiving desk fitted controls 1232. New original Freeport figures:
wash assembly 1352, dish cradle 720, oven front 820, reusable stockpot set 920,
chiller facing 408, meal tray 508, clean tray stack 324 and return fascia 30. New dining table 664, two-seat bench 744, crew notice 660 and waste sorter 636. Freeport now uses 52 genuine model instances (29,532 triangles and 197 material groups, not measured hardware draw calls), with 8,608 visible furniture triangles contained in the original 32 collision component volumes. All 2,100 original/new compiled Freeport sweeps have zero spatial difference. Clinical bed 1320, headwall 432, prep cabinet 612 and diagnostic monitor 348 triangles. Helix now uses 28 genuine model instances (14,590 triangles and 154 material groups), with 4,116 fitted visible furniture triangles inside the 18 original SOLID volumes, both supported worktop models and unchanged actual practical lens. A separate 2,100 original/new compiled Helix hull traces have zero spatial difference. The complete reusable OBJ/MTL + original material texture set
is ~4.9 MiB uncompressed, not a per-station asset copy.

Cinder's two additional editable Scener prefabs are the tall five-section
FurnaceCrucible (three instances, repeated exact source) and the pressure
service panel (1,392 and 1,048 real nondegenerate triangles respectively) with real valve wheel, two gauge wells, a dedicated original
foundry-specific status display, three illuminated inspection-bezel sets,
conforming bolted removable doors, cast retaining bands / reinforcing
channels and separate narrow light slots. Locally mounted work luminaires
light and shadow the actual shell; no global exposure or fake camera fill. Their model-appropriate chart nets are cooked
through the same Harbor paint and normal/AO compiler, with lower world-scale
texel density only for the nine-metre reusable vessel and a finer wall-panel
atlas. The former render-only simple vessel brushes become collision-only;
all their original physical convex volumes, practical light faces and duty
paths remain. The meshes receive actual Q3 vertex lighting and cast room
shadows. No substitute probe, duplicated mesh or new user asset dependency.

Sluice's `FilterSeparator` is one original 1,372-triangle editable Scener prefab, reused on both settling tank lids. The three membrane cartridges are separated by real open space; their inlet plenum, upper union, guard rings and handwheel read at normal walking distance without relying on decals. Two 512² chart sheets carry the housing finishes. The build reuses the kit’s gauge and FILTER markings on their own properly oriented instrument faces. The permanent assembly is baked into world model zero. It has no dynamic shadow card; adding it does not repartition or alter the original 48 props' shadow atlas. Supports, both insertions, a joined overhead service return and a 64 cm standing-hull witness are checked in the compiled BSP, not inferred from the source mesh.

To reproduce the checked-in filter art bytes, use the canonical Scener binary above, Python 3.9.6 and Pillow 11.3.0. Exporter inputs are checkout-relative so the raw OBJ receipt is portable. The map cooker uses Python 3.12 and stages the checked-in corners; it does not rerasterize or repack unrelated props.
