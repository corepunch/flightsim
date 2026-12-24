# Original station fixture kit

Driftline uses separate low-poly authored props, not additional BSP decoration
brushes. Twelve hero assemblies (cargo tug, dock crane, pressure-cassette pallet,
avionics pedestal, fitted receiving desk and seven functional Freeport galley fixtures) are editable centimetre Scener `.blk` files in `scener/`:
named cast profiles, real lathes and smooth curved surfaces, purposeful open
trusses, braces, collars, boots, seals and independent emissive lenses.
The remaining supporting fixtures are independent Signal Breach-style
section/loft recipes in `station_props.py`.

To rebuild only the models/art:

    export SCENER_EXPORTER_PATH=/path/to/orion-ui/build/exporters
    python3 games/driftline/art/station_props.py --scener /path/to/orion-ui/build/bin/scener

Use the real Scener OBJ plugin; the verified canonical source revision is
`70defd25072dbd2c460cbb8379e2246b66f22523` in corepunch/orion-ui.
The normal map cooker deliberately does not rebuild separate models.
Verified headless canonical exporter output (twenty original prefabs, zero checker
warnings/errors, repeated exports byte-identical) can also be supplied by
`--exports`, with SHA256SUMS + original check JSONs of the exact source run.

The Scener OBJ corner stream is read by the actual Harbor `prop_geometry`
functions, preserving hard/soft surfaces, measured circumferential chart nets,
and native CCW winding. Remove only true zero-area lathe pole triangles (the
canonical exporter repeats apex coordinates); validate the remaining UV triangles.
The exact Harbor C++ `bake_props.cpp` uses object-space finish, physical hard-edge
wear and 192 deterministic directional visibility rays. Hero paint receives
60–240 pixels/metre across one to three 512² sheets each, plus intentionally
mapped, hand-authored original instrument/printed overlays. The rest of the kit
uses the shared 128² periodic metal/repeat palette at 160 pixels/metre, shared
compact detail maps and a licensed Russo One OFL font for original tiny print. Eight independently drawn display charts distinguish
flight navigation, cargo, engineering, medical, contracts, receiving scan,
maintenance and a deck plan; the small instrument artwork is illustrative
UI, not a second live simulation or trade interface.
No commercial-game mesh, DDS, texture derivation or WIP material pack is used.

Driftline props select the existing default parts/ObjLoader baker, not Apple's built-in OBJ importer. The common OBJ baker now accepts explicitly opted-in XYZRGB linear vertex color (\`# vertex-colors linear-rgb\`) while
preserving the old uncolored OBJ contract and default normal. Every production
prop includes explicit authored normals and per-corner UVs; the runtime samples
BSP lightgrid, reuses material templates per model, and adds a bounded atlas of
actual projected geometric contact occlusion for floor-standing fixtures.
This contact receiver does not replace the independently baked Q3 lightmap.
Only the scanner status lenses change alert emission, never its entire housing.

`station_dressing.py` has explicit station-local support assignments. Outside Freeport and Helix the existing BSP solids and lightmaps are unchanged.
Each individually recompiled Freeport/Helix world uses four RGB radiosity
bounces. All original door routes, gameplay terminals and ten ship inventory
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

Current source model kit: 46 types, 26,978 actual triangles summed across unique
models; hero crane 1256, cargo loader 1224, pressure cassette 1308 and bridge
console 540, receiving desk fitted controls 1232. New original Freeport figures:
wash assembly 1352, dish cradle 720, oven front 820, reusable stockpot set 920,
chiller facing 408, meal tray 508, clean tray stack 324 and return fascia 30. New dining table 664, two-seat bench 744, crew notice 660 and waste sorter 636. Freeport now uses 52 genuine model instances (29,532 triangles and 197 material groups, not measured hardware draw calls), with 8,608 visible furniture triangles contained in the original 32 collision component volumes. All 2,100 original/new compiled Freeport sweeps have zero spatial difference. Clinical bed 1320, headwall 432, prep cabinet 612 and diagnostic monitor 348 triangles. Helix now uses 28 genuine model instances (14,590 triangles and 154 material groups), with 4,116 fitted visible furniture triangles inside the 18 original SOLID volumes, both supported worktop models and unchanged actual practical lens. A separate 2,100 original/new compiled Helix hull traces have zero spatial difference. The complete reusable OBJ/MTL + original material texture set
is ~4.9 MiB uncompressed, not a per-station asset copy.
