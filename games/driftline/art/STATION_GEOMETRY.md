# Station-local geometry and release evidence

`build_interiors.py` authors convex, +Y-up station-local metre geometry. It writes Quake III v46 using (x,-z,y) at 32 units/m; the ship, five station IDs, 28 terminal identities/poses and original crew/freight props remain intact. There is no enormous BSP for empty space. Chart lamp faces locally, not from tile/world UVs; rail strips repeat longitudinally and clamp across the section. ID stems with legacy deck names are semantic identifiers only. Shipping diffuse/emission/provenance: `resources/industrial-surfaces`.

## Physical spaces

* Drift’s existing 28 × 12 m gate is an actual opening (not a playerclip). Satellite yards each have a 24 × 12 m flight berth outside the personnel airlock. Their centres, outward normal and finite approach endpoints are explicit in `dockingPortal`. Mooring arms keep the enclosing sky beyond the rotated maximum ship hull on approach. Gameplay must transform ship positions into station-local space once and must never treat the aperture as an infinite hole.
* At Drift an 8 m check-in hall opens into a 36 m exchange. The separate lounge has a real 1.2 m ascent; its rail stops on either side of the door. Freight and lounge wings have non-overlapping L shaped footprints. The original crossed boxes accidentally walled in the security desk.
* Drift's south freight receiving strip has a raised roller line, shielded inspection throat and an accessible operator panel, a three-tier rack, and a mounted overhead trolley carrying a cassette. Conveyors and cranes are scenery rather than simulated cargo transactions; their solid geometry, localized emitting lenses and real support structure are part of the BSP. The freight aisle at z=54.8/57.2 and the west-to-north turn remain open for crew and player; terminals and inventory are unchanged.
* Two 4.5 m passages at opposite sides of the exchange lead through chamfered portals onto an upper service gallery. Landing, left turn, 15.5 m transverse bridge, right turn, return through a different exhibition door. The deck is a structural brush between actual landings; there is a 2.8 m lower plant floor, with two pairs of sleeved machinery and task lamps. It is not a pit painted on a flat plane.

* Sluice's exchange now looks through a 6.50 m observation bay into the working filter gallery. A 1.04 m solid sill, closed lintel and narrow mullions divide three real sightlines; both original service doors remain the only crossings. The elevated operator walk still surrounds the two settling tanks. Two detailed, vertex-lit filter heads stand on their actual lids; the overhead backwash pipe clears the walkway and physically joins the east return. Set-in work lights illuminate the equipment independently of station exposure. `FILTER DECK` faces the exchange and `WATER RECLAIM` faces operators on the bridge; both are painted on real wall, not panels. The final BSP, including original doors, sightlines, physical supports, worker clearances and baked vertex colors, is checked by `python3 games/driftline/tests/test_filtration_deck.py`.

## Static authored models, Q3 vertex lighting and shadows

Scener files/models remain independently editable; `World.place` positions and
angles in the gameplay sidecar are the authoritative placement data. At cook
time each non-movable, non-WallInk placement becomes an ordinary Quake
`misc_model` instance. Reused local-space Wavefront OBJ/MTL material groups
preserve the original explicit corner normals and UV charts. The NetRadiant
OBJ importer converts +Y-up to Q3 +Z-up and original bottom-origin
Wavefront V to the same top-origin V used by `ObjLoader`; spawn flag 64
preserves authored normals. There is deliberately no extra V inversion. The source vertices are scaled by 32 units/metre. This is separate
per-placement model insertion, not one huge same-material station mesh.

The static model shader roles `textures/drift-props/*` resolve original model
albedo (or the selected explicit industrial profile). They are nonsolid,
vertex-lit triangle surfaces, cast/receive real Q3 shadow rays and keep the
same visible geometry in model zero. The room's real lights and four-bounce
lightmap bake include their occlusion. No shadow cards for static fixtures,
no per-object camera fill or double lighting. Collision remains the existing
explicit convex brush set; render-only model triangles do not add solid
brushes. Wall lettering still projects only onto the room's lightmapped
geometry.

The runtime imports real Q3 vertex RGB in its existing linear color stream
and uses the original material in Constant mode; emissive lens/terminal
output stays separate. Static sidecar rows have `baked:true`, meaning the
BSP holds the only visible instance. Movable cargo and people still use the
existing runtime model/illumination path (including changed cargo inventory).
Scanner warning lenses retain their real asynchronous emissive state without
duplicating the scanner mesh. Shipping omits the unused independent static
SCN files and the convex authoring JSON; source and regeneration stay in Git.

The private profile's source receipt now includes original model/MTL/texture
inputs, and therefore requires a genuine new cook. It must not be resealed
against an old model-free BSP. Use the same supported NetRadiant q3map2
version as the clean compiler and run the actual corner verification below.

## Rebuild and verify

1. Read the common kit provenance. Run `python3 tools/art/test_industrial_surfaces.py`. Never use the private art pack for a clean install.
2. Run `python3 games/driftline/art/build_interiors.py --q3map2 /path/to/q3map2`. This cooks BSP, VIS and four-bounce RGB lighting. The legacy `--skip-compile` creates no BSP and does not qualify as a gameplay check.
3. Run `python3 games/driftline/tests/test_static_prop_bsp.py` to check every compiled original triangle/corner UV and normal, actual color range, PVS membership and no additional collision. Run `test_static_prop_shadows.py --before /path/to/old/cooked/maps` to compare real shadow luxels and exact physical collision. Run `python3 games/driftline/tests/test_surface_charts.py`, followed by `OPENBLAS_NUM_THREADS=1 python3 games/driftline/tests/check_compiled_stations.py`. The latter reads all six final BSPs, tests actual convex collision brushes, precomputed visibility and RGB lumps, clearance of portal and jambs, the native player hull/step, all terminal/use bounds (stricter than the real 3.2 m interaction radius), support on the central bridge above real void, and the uphill doorway.
4. For interactive acceptance, capture genuine game views from both sides of the main bridge, on a dark-to-lit passage, at the uphill endpoint, and looking into an outpost from the approach. Python BSP visualizations are diagnostic previews, **not** native screenshots.

### Airlock services

The airlock has four three-metre bays between the corner posts and side
doors. Each rack uses one floor clip. The louvres and upper pipes mount on
the existing wall above it. Changes to the shared lower bank also require
the [Cold Return cook](../../signal-breach/README.md).

```sh
python3 games/driftline/art/station_props.py --update-baked ServiceSill ServiceLouvres
python3 games/driftline/art/build_interiors.py --world drift --q3map2 /path/to/q3map2
python3 tools/bsp/patch_grids.py games/driftline/maps/drift.bsp -o games/driftline/maps/drift.q3grid
python3 games/driftline/tests/test_station_prop_support.py
python3 games/driftline/tests/check_compiled_stations.py drift
```

### Drift exchange service gallery

The existing exchange's two 4.5 m landings and 4 m-wide suspended bridge
remain above a real 2.8 m pit. `station_exchange_plant.py` fits the actual
process equipment around that route: two low circulator skids and two raised
pressure receivers, connected by separate smooth supply/return
header meshes, flanged pipe unions, roof-supported downward inspection practicals,
edge girders and directly wall-written PLANT wayfinding. No extra light
sources float in the room; the existing ambient, bounce scale and global
point/spot inventory are unchanged. The retained room is an internal pressure
plant, not another exterior observation lounge.

The original low-poly mesh recipes use the existing paint and label materials.
Rebuild only these four independently reusable fixtures from source, without repacking any
other station texture or contact atlas:

```sh
python3 games/driftline/art/station_props.py --update-baked ExchangeCirculator ExchangeReceiver ExchangePumpHeader ExchangeReceiverHeader
python3 games/driftline/art/build_interiors.py --world drift --q3map2 /path/to/q3map2
python3 tools/bsp/patch_grids.py games/driftline/maps/drift.bsp -o games/driftline/maps/drift.q3grid
python3 games/driftline/tests/check_compiled_stations.py drift
python3 games/driftline/tests/test_static_prop_bsp.py
python3 games/driftline/tests/test_station_prop_support.py
```

Each fixed fixture is a compiled `misc_model` with actual Q3 vertex RGB,
not a runtime independent node, texture-only prop, or new contact card.
The authored playerclip and internal solid base/pipe-core collision are independently validated against
actual BSP brushes and real floor support. The gallery witness additionally
walks the actual exchange loop, photographs five matched stock/candidate
views with the native DRenderer/SceneKit camera, then returns to the real
market terminal and buys food. Review PNG outputs and camera/source receipts
are retained as Actions artifacts rather than committed to the repository.

## Local Andromeda WIP, never for distribution

**Working art profile:** use `andromeda-wip` during private development; a new clone / App Store build still defaults to the completely independent CC0 artwork. Use the owner's already-authorized **original** folder or mount a private Drive cache. There is no network fetch or credential in the build. With a checkout-local pack, only an entirely untracked, ignored `resources/ts_andromeda` is accepted. Do not copy unlicensed images, derivative normals, lightmaps or WIP screenshots to Git/GitHub/CI.

```sh
export FLIGHT_SURFACE_PROFILE=andromeda-wip FLIGHT_PRIVATE_DEVELOPMENT=1
export FLIGHT_PRIVATE_ASSET_CACHE="$HOME/Library/Caches/CorePunch/FlightSimPrivate"
# Alternative to filling "$FLIGHT_PRIVATE_ASSET_CACHE/andromeda-wip/ts_andromeda":
export FLIGHT_ANDROMEDA_SOURCE="$PWD/resources/ts_andromeda"
python3 tools/art/industrial_profile.py  # validates all 252 original hashes, and emits one shared registry
python3 games/driftline/art/build_interiors.py --q3map2 /path/to/q3map2
# Optional short iteration: --world ship. An app still needs all six certified BSPs.
python3 games/driftline/art/verify_interiors.py  # offline diagnostics in the PRIVATE cache
```

All diffuse, masks, two derived magenta maps, source-license texts, previews, map sources, per-world cook receipts and private BSPs stay in the external cache. The released prop atlas and game-owned signs are shared without relicensing. The materials database uses the same filenames, shader roles, lamp masks, trim sampling and mission sidecars in both profiles. Private map staging refuses stale geometry or a mixed/partial bake. Never ship this profile: disable both variables for shipping / Release; normal staging restores and verifies exact public BSPs even when an existing application bundle was previously staged with private maps.

Signal Breach can use the same local registry: pass the printed directory to `cook_cold_return_bsp.py --surfaces`, with `--work "$FLIGHT_PRIVATE_ASSET_CACHE/andromeda-wip/q3/cold-return" --out "$FLIGHT_PRIVATE_ASSET_CACHE/andromeda-wip/cooked/signal-breach/environment/cold-return"`, then run `python3 tools/art/industrial_profile.py --seal-cold`. Public signage and the original gameplay sidecar remain untouched in both profiles. Private development is not approval for commercial distribution.

## Playing the interiors

The human-scale paths begin at existing docking doors, not at a detached
replacement level. The main port's customs forks toward the passenger lounge
(1.2 m above the dock) or around freight handling, then over a grated bridge
across a 2.8 m equipment pit. Sluice's two entrances surround waste-water
settling tanks and lead to a real cross-deck. Cinder has a lateral turn into a
tall furnace bay; three hearths are inspected from an L-shaped service catwalk.
Freeport has four tables, paired booths, a real galley queue, a 23cm-deep wash basin, a tapered extraction hood over the induction worktop, open supported serving shelves, chilled storage and a real rear tray-return opening. Original Scener appliance hardware and utensils sit on their exact physical supports, with a warm local dining practical and distinct neutral work lamps. The four dining tables and eight divided, fabric-padded benches are editable independent Scener models, baked into the static BSP draw geometry: their original 32 physical component volumes remain solid, invisible Q3 brushes (not player-only clips). The lower rear/west dining wall uses a dark cool-slate metal liner with oxide bands beneath the oxide wall, all in the old wall envelope. An original three-card crew notice and two-pocket sorting unit are mounted to the existing wall and return trunk. There is no duplicate visible solid furniture, altered public doorway, or steward route. An independent compiled oracle compares the original and new camera, standing collision and point traces at 2,100 deterministic segments in the mess; all are identical. Helix's decontamination arrivals lead to the
exchange, sample receiving, containment gallery and isolation infirmary. Two independently detailed, upholstered treatment beds, bedside gas/monitor cabinets and a sample preparation worktop have replaced the original visible opaque boxes by true-solid collision clips and separately authored Scener models compiled into the BSP. Every old physical component volume, the original specimen case/diagnostic worktop mounts and the original actual bedside/exam/door lamp geometry, powers, aisles and med-tech posts remain unchanged. The clinical deck retains its separate clinical material palette and localized practical pools. The original/witness compiled hull comparison gives zero difference in 2,100 traces; gallery and isolation-room walking routes remain open.
The freighter is deliberately smaller: boarding ramp, working cargo hold,
narrow avionics run, then helm. Zone labels and signs name actual accessible
rooms; they are not a substitute for portal geometry or floor collision.

Coordinates for ship docking, mission anchors and floor probes stay in station
metres (+Y up); the Quake compiler alone converts to 32 units/metre. Do not
expand space to a giant BSP. Test the final baked hull with a live walk and
flight; an abstract grid can appear clear even when the real capsule sticks.

## Lighting, lettering and review

The night-shift look is authored in the static light field. High-contrast hot
doorway strips, built-in hoods and individually placed work pools illuminate
nearby panels. Long-range identification lamps are not free fill lights.
Use masked albedo/emission pairs for light sources and four q3map2 bounces.
Darken the broad sources and keep the actual indicator lens bright, rather
than dialing down the camera exposure or scaling a final screenshot.
station_lighting.py owns non-Helix power budgets; station_helix.py keeps its
separate clinical/readiness lighting. station_signage.py uses the bundled, unmodified SIL OFL Russo One font for
room navigation only. Terminal and HUD typography are unchanged. Mounts are
explicit station-local wall centres, outward cardinal directions and ink
heights in metres. Wayfinders are diffuse paint, not lamps, signs or solid
props. The renderer clips glyph masks to the existing wall triangles, sharing
their baked lightmap UVs and visibility. Thus both clean and private-material
worlds use their own actual irradiance, without any extra BSP brushes.
Run `python3 games/driftline/tests/check_wall_ink.py` to validate all mounts.

Review real gameplay with the same camera and HUD at the same pose for each
change. Compare a masked-material region, a floor patch, and an actual lamp
peak separately; all-image brightness alone rewards both clipping and crushed
shadows. A useful reference is tall, recessed industrial portals with a warm
perimeter, so the destination stays identifiable when floor panels are dark.
Checks should include an unlit-lamp bake on identical geometry if changing
emission: a bright bitmap alone says nothing about light on adjacent surfaces.
Release defaults to the provenance-verified CC0 pack. Explicit development-only
Andromeda uses the external private cache and separate authored-map receipts;
see tools/art/INDUSTRIAL_PROFILES.md. Never stage its maps or textures in Git.

Cinder's actual three furnace vessels are separate original Scener pressure
shells, not wall-textured octagonal BSP cylinders. The exact fifteen original
convex band solids remain true invisible solid brushes; no new player-only
collision or fake hull. All nine original amber inspection practicals retain
their actual geometry and power. Four new shielded, physically suspended
work-lens sources light the reachable catwalk and the original west-wall
controls; global ambient/minlight/brightness and the other stations are
unchanged. The west service strip is the exact original structural wall with
an authored washable lower finish, not an overlapping face. The detailed
pressure control is mounted at the existing accessible rear service deck
(z37.3) next to the real furnace operator's working post, rather than across
the open pit at the former decorative valve position (z30.5). Its actual
shielded local work hood follows the controls. Both the existing floor
support and the operator/ordinary player sightline are certified. The
separate compiled support oracle checks each model triangle piece against its
physical bands, the nine exposed luminous faces and all original work paths.


The Cinder berth's four actual side workbanks are offset from the same
physical service/outer Z pads in the existing hangar registry. Each 2.8m
luminous tilted face has its own UV, a physical wall-engaged convex casing and
zinc hood that shields backward/upward spill. The inboard housing maximum
is 1.35m from the original side wall, clear of the ten models' parked
and above-transfer envelopes. They emit into the real Q3 bake and lightgrid;
no unmounted light, duplicated visible model, camera fill, or global ambient
boost. The separate compiled gate measures exposed luminous front faces and
local floor pools and retains the parking and crew clearance checks.

### Narrow satellite inspection lighting

Measured Cinder, Sluice and Freeport service pads use the same wall-engaged
angled workbanks and four narrow ceiling inspection lamps at the actual pad
centres. In narrower satellite bays a broad ceiling lens washed out the
central transfer aisle; these independently visible 1.2 x 3.1m lenses use
28cm-deep side glare skirts and four actual roof-engaged steel drops. Their
lowest 11.66m projection is above all real 9m transfer-height and maximum
hull bounds. All points/spots and existing surface powers are unchanged.
The real Q3 four-bounce output must retain localized floor contrast and
actual directional grid response at hull-height sample points. Native
movable hull materials are validated separately; no global exposure change.

### Drift inspection-pad lighting

Four previously underlit service pads receive steel-suspended downward work
lenses at 12.38 m minimum height, securely mounted into the 16 m hangar roof.
Their footprint is entirely above the actual 9 m transfer-height and maximum
hull bounds. No new point/spot lights or global ambient change; the two rear
berths retain the original sources. The actual four-bounce BSP is checked by
`test_drift_berth_lighting.py` and every real parking fit/approach/crew path
by the existing parking certificate.

### Curved observation pressure decks

`station_observation.ObservationDeck` builds an actual 180-degree convex hull
promenade from a dimensional plan: a rectangular access vestibule, semicircular
pressure deck, flush radial walkway, lower and upper sloped hull bands, and
segmented glass retained by solid pressure ribs. Helix has ten optically clear,
collision-solid panoramic bays; the terminal cheeks are opaque. The rounded
floor and roof are true brush solids. Five continuous quadratic Q3 patch strips
provide the visible curved inner wall, rolled rails and overhead soffit, all
backed by convex structural collision. The same shared sky draws normally
behind the actual glazing; no sky photos, local window cameras or screen quads.

The original Helix entry, seats, bar, service consoles and worker posts remain.
The two fitted service cabinets move to the real opaque end walls; SHIPYARD ink
is painted on the existing south wall next to its unchanged console. The new
public lounge zone follows the wider hull. All other stations are unaffected.
`tests/test_observation_windows.py` reads real BSP pressure-seal brush collision,
actual tessellated patch/brush/model optical occlusion, curved floor support,
standing panorama coverage and the original wall ink count from the final bake.

Cinder's shorter industrial lounge uses the same modular arc with ten
pressure sections and eight slimmer panes. Its rectangular entry keeps the
old door and functional roof fixture/ribs; only the entry-side posts remain,
so neither a freestanding chord post nor the rounded pressure hull takes the
existing steward/engineer work position. As with Helix, only the affected
SHIPYARD stencil moves to a real retained opaque wall, never a sign panel.
The eye-height panorama and actual worker posts are checked against the real
compiled draw triangles and pressure hull, not source-reported dimensions.

Drift's departure lounge uses a larger fourteen-section, twelve-pane pressure
arc on the original raised 1.2m crew deck. Its original 5.4m south door and
uphill approach remain exactly as authored; the west exchange partition
remains opaque. The floor uses a flush repeatable pressure finish, not the
single fitted hangar-platform artwork. Three recessed shielded neutral work
lenses light the radial circulation with real baked emitting surfaces. No
extra point/spot, ambient, exposure, or existing hung fixture power changes.
The existing lounge broker, steward, visitors and cleaner keep their exact
work and aisle anchors. The compiled oracle measures collision, optical
coverage and navigable access relative to the actual elevated floor; all
original route stencils and interactions remain where authored.

The departure gallery now looks onto two freestanding exterior service banks.
The dish and radiators are original editable Scener models compiled as
vertex-lit `misc_model` triangles, while the platform and brackets are
ordinary Q3 geometry. The inclined rear wall remains opaque, so the panorama
is seen through the actual pressure bays: no painted window, duplicate sky
dome, or forced-visible exterior mesh. The aligned viewing seats keep real
collision. Wall lettering uses the two existing stencils on the opaque
bulkhead, with no new label atlas or extruded sign.

**Material boundary.** The nine observation roles reuse existing color and
emission images and UV samplers in the shipping CC0 kit. The optional local
working profile can substitute three wall/soffit materials without changing
navigation or the tactical game's Cold Return registry. Never pair a different
lighting bake with the same level screenshot: exterior equipment uses the
actual baked vertex colors and interior panels use the actual BSP lightmaps.

**Review.** Use the two camera inputs in
`games/driftline/tests/departure-gallery-route.json` with the existing
`CrewWorldWitness`. It walks to the lounge through gameplay input and
writes ordinary private game frames plus clearly named `environment-*.png`
frames at those same ticks. For the latter, only the rendered character nodes
and HUD are excluded; geometry, lighting, sky, camera and the simulation stay
unchanged. Use the clean profile for public screenshots and verify the BSP,
material registry and sidecar hashes before publishing them.

For a native review without a licensed wardrobe, run
`games/driftline/tests/review_departure_gallery.sh <base-commit> <output-dir>`
on a Metal-capable Mac. This uses the production DWorld controller, DRenderer,
compiled BSP and original Kestrel sky. The full DMode startup guard is not
bypassed: this art witness does not initialize DMode. It walks the same nine
goals on both maps, verifies matched cameras, excludes the entire cast from
both captures, and writes four PNGs with geometry/material and motion receipts.
