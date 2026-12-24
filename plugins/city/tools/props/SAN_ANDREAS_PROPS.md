# San Andreas prop reference and Harbor backlog

Use this alongside the [Scener modeling guide](STREET_PROPS.md#start-a-new-model).
Start with a location and its most repeated object. Compare the number of
different designs, how many copies occur together, their cost on screen
and how the pieces share materials. Build original Harbor geometry,
textures, graphics and arrangements. No reference game files are needed
to build or run Harbor.

## Filling stations

The local world catalogue places each of `laepetrol1a`, `sw_gas01`,
`ce_roadsidegas`, `nt_gasstation` and `des_ngassta` once. Their meshes span
405–1,128 triangles. The separate `petrolpumpnew` has 328 triangles and
40 placements. This supports fitting a station to its lot and reusing
parts like dispensers within it. These counts describe the sampled models
only.

## Next Harbor sets

These are proposed first batches. The reference observations below guide
their scale and variety. Check the [cooked inventory](STREET_PROPS.md#cooked-kit)
and current placements before starting each batch.

| Priority | Build together | Reuse and review |
|---|---|---|
| 1. Restaurant | One straight wooden dining chair, one metal café chair, a square two-seat table and a rectangular four-seat table. Share a leg or frame definition and vary the top length. | Try oak and iron for the café, walnut and upholstered seats indoors. Try two chairs first, then four. Preserve both ends of the aisle and window views. |
| 2. Flowerbeds (клумбы) | A straight raised trough, matching corner and low circular bed. Reuse an edging cross section, a recessed soil surface and a few clumps of foliage. | Try paired beds at an entrance and a run on a promenade. Keep real depth inside the lip. Check seams, soil height, plant roots, curb clearance, collision and the view from above. |
| 3. Waterfront | [Parasols](STREET_PROPS.md#beach-parasols), [two lounger poses](STREET_PROPS.md#beach-loungers), [picnic tables and life rings](STREET_PROPS.md#picnic-tables-and-life-rings) are in the kit. | Use the [waterfront inventory](WATERFRONT.md) to plan the promenade and dock sets. Keep the aisle behind each picnic group and the boarding route beside each ring clear. |
| 4. Inland and service streets | Timber and mesh fence bays, end post, gate, utility pole, dumpster, bags and a box pile. | Build a continuous lot edge with an opening, then a short service cluster at the back door. Reuse the crate and utility kit. Avoid scattering identical debris down every street. |
| 5. Centre and transit | Bollard light, post box, covered stop, kiosk and street food cart. | Reuse the existing lamp, stop, news box, phone and transit bench where appropriate. Keep the queue beside the walking lane. Check sightlines over low furniture. |
| 6. Work sites and docks | Cone, barricade, scaffold bay, ladder, pallet and floodlight. | Repeat one bay and terminate the run cleanly. Put stripes and warning graphics in shared print. Leave space for vehicles and service gates. |

### First restaurant pass

The stand-alone booth model reserves 2.28 × 1.94 m.
The existing free-standing tables are coffee tables, 44–53 cm high.
Start the dining set at roughly 45 cm seat height and 74 cm tabletop
height. These are suggested Harbor dimensions. Check seat width, knee
space under the apron and the pulled-out chair footprint in the actual room.

Make two- and four-seat layouts from the
same parts. Choose a fixed assembly when chairs always stay in place and
need shadows from the tabletop. A separately placed chair has its own AO
and receives no baked occlusion from a separate table. Use the same
placement data for orientation and collision. Check the door, route to
the back, window view, seated eye level and far LOD before expanding.

### First flowerbed pass

[BlockPlantRenderer](../../render/BlockPlantRenderer.m) supplies
photo-textured trees and palms.
Start with a raised border around existing planting. Choose a single owner
for the soil surface and plant anchors so two soil meshes never overlap.
Use square-edged sides for a trough and a revolved rim for a pot. Join
adjacent segments without duplicate end caps. Keep the far rim visible.
Give the opaque base a footprint and keep leaves out of pedestrian collision.
The prop baker handles opaque RGB surfaces. Keep foliage cutouts in the
plant renderer and follow the [environment texture rules](../../../../games/harbor-district/README.md).

## What repeats by district

These are **selected static placement counts** from the local PC edition.
Each pair is **model ID × instances** in the named map zone. The peak
column counts only the first listed ID in the busiest 100 × 100 map-unit
cell within that zone. It helps distinguish long runs from isolated props.
The zones vary in size, include water and roofs, and can overlap. A cell
is a planning sample, not a simultaneous visibility measurement.

| Place and zone key | Examples counted | Peak | What to carry into Harbor |
|---|---|---:|---|
| Santa Maria Beach · SMB | Park bench 1280 × 32, bollard light 1215 × 26, palm 620 × 19 | 8 | Repeat a recognizable bench and low lighting along the walk. |
| Verona Beach · VERO | Park bench 1280 × 45, picnic table 1281 × 30, planted box 638 × 16, lounger 1255 × 10 | 12 | Give the promenade, picnic area and sand different furniture. |
| Ganton · GAN | Timber fence 1408 × 56, mesh fence 1468 × 32, pole 1307 × 16, box 1230 × 11, bag 1265 × 5 | 22 | On older residential blocks, fence runs and utility lines do most of the work. Group small objects at gates. |
| Idlewood · IWD | Mesh fence 1412 × 97, pole 1308 × 66, fuel pump 1676 × 4 | 34 | Shared boundary pieces plus a small, distinct service station set. |
| Downtown Los Santos · LDT | Bollard light 1215 × 94, park bench 1280 × 27, dumpster 1227 × 12, bag 1265 × 12 | 28 | Separate public frontage from service alleys. |
| Pershing Square · PER1 | Park bench 1280 × 20, bus sign 1229 × 4, post box 1258 × 3 | 16 | Repeated seats define a square. A few functional objects identify the exits. |
| Market · MKT | Lamp 1297 × 124, traffic signal 1283 × 66, planted box 638 × 18 | 11 | A continuous lighting pattern with localized planting near shops. |
| Cranberry Station · CRANB | Stone bench 1256 × 12, waste bin 1235 × 7, news stand 1289 × 4, phone 1216 × 4 | 12 | A dense waiting area can reuse four familiar designs. |
| Ocean Docks · LDOC | Mesh fence 1412 × 31, floodlight 1278 × 15, double AC unit 1635 × 15, rail crossing 1373 × 4 | 9 | Emphasize perimeter, servicing and overhead lighting. |
| Blueberry Acres · BLUAC | Pallet 1685 × 6, ladder 1428 × 3, scaffold 1426 × 2, site cabin 1684 × 2 | 6 | Build a coherent work area with a few repeated pieces. |

Other useful combinations from the same count include **Chinatown**
(24 lamps of ID 1568, five carts of 1342 and four trolleys of 1349),
**Doherty** (15 floodlights of 1278 and eight cones of 1238) and
**Palomino Creek** (94 wooden fence sections of 1408 and 59 poles of
1308). A distinctive lamp or cart can give a street an identity while
most of its furniture stays shared.

## Model families to browse

These are model definitions. Presence in a dictionary does not establish
placement in a particular room or neighborhood. A texture dictionary
(TXD) can serve many models and contain several different images.
Use the [chair](https://citwiki.com/CITtools/Objects/category/chairs/),
[table](https://citwiki.com/CITtools/Objects/category/tables/) and
[beach](https://citwiki.com/CITtools/Objects/category/beach/) indexes for
visual lookup by ID.

| Family | Reference examples and structure | Useful distinction |
|---|---|---|
| Dining and coffee tables | `CJ_TABLES` has 47 model IDs. The numbered LOW, MED and SWANK sets each have six dining tables and six coffee tables. Nine numbered dining chairs plus 2310 and 2357 complete the dictionary. | Vary construction, shape and finish independently of seating capacity. |
| Restaurant, diner and bar | Separate chair 1720, stool 1805, folding chair 1810, combined table and chairs 1825, diner units 1968–1970 and 2027, taps 1541–1542. The small diner dictionary `mp_diner2` groups room, tables, seats and condiments 18058–18061. | Decide which props move independently and which sets can bake together. |
| Pots, flowerbeds and parks | Planter 637 and planted variants 638 and 640, pot 644, flower clumps 817 and 869, shrub props 1360, 1361 and 1364, office plants 2001, 2010 and 2011. | Give borders and foliage separate variation. Reuse plant clusters across container shapes. |
| Sand and leisure | `od_beachstuff` includes net 1639, towels 1640–1643, lotion 1644 and loungers 1645–1647. Also look at 1255, beach ball 1598 and picnic table 1281. | A flat print can carry a towel. Keep the support shape on raised furniture. |
| Homes and hotels | `CJ_SOFA` has 22 IDs, including paired single and long seats. The `CJ_HOTEL` family spans 15 IDs across three dictionaries, including dressers and single and double bed sets 2562–2564. | Start with one coordinated room set. Extend width by repeating a module. |
| Office, bank and agency | `CJ_OFFICE` has 54 IDs including swivel chairs 1714–1715, visitor chairs 1721–1722, cooler 1808 and desk 1998. | Add a visitor side and a working side to the existing desk and counter. |
| Shop and kitchen | `CJ_SS_1` through `CJ_SS_4` cover 24 IDs, including centre, left and right modules 2535–2537. `CJ_KITCHEN` has 46 IDs including fridge, tall unit, low unit and sink 2127–2130. | Share bay widths and finish the ends. Use a reusable print area for stocked shelving. |
| Service and construction | Dumpsters 1227, 1415 and 1439, skip 1365, cone 1238, barrier 1228, scaffolds 1426 and 1436, ladder 1428, covered sections 1519 and 1521. | Build straight runs, ends and a single work cluster before making decorative variants. |

## Mesh comparisons

These are **PC DFF geometry triangle counts** from individual reference
models. Use them as PS2-era complexity comparisons. They do not measure
PS2 hardware limits, rendering passes or every LOD. Compare against
[Harbor's final cooked triangles](STREET_PROPS.md#cooked-kit), including
vertex AO splits. Check equivalent assemblies and their repetition.

| Subject | ID → triangles | Material or shape cue |
|---|---|---|
| Dining chair | 1720 → 142, 2123 → 134, 2121 → 208, 1811 → 240 | One finish can suffice. 1811 pairs chrome with wood. |
| Table alone | 2115 → 60, 2030 → 144, 2080 → 120 | Wood, marble and dark wood respectively. |
| Dining group | 1825 → 556, 1969 → 292, 1968 → 508, 2027 → 748, 1970 → 1,272 | 1825 shares a chair texture with 1720. The larger diner units also reference condiment and dispenser textures. |
| Planter and flower clump | 637 → 18, 638 → 34, 640 → 50, 817 → 40 | The three planter models reference the same two images. |
| More detailed planted pieces | 1361 → 234, 1360 → 296, 1364 → 612 | A shared dirt and plant palette gains slatted wood on 1364. |
| Beach | 1641 → 2, 1639 → 62, 1255 → 232, 1645 → 384 | Towel, net and two different lounger types. |
| Public furniture | 1280 → 164, 1256 → 264, 1281 → 152, 1235 → 136 | Park bench, stone bench, picnic table and bin. |
| Street detail | 1215 → 96, 1258 → 66, 1227 → 66, 1238 → 20, 1228 → 60 | Bollard light, post box, dumpster, cone and barrier. |

For example, four 142-triangle chairs and a 60-triangle table cost 628
triangles before any extras. Six such groups would cost 3,768. Harbor's
six existing near booths total 6,492. Check the far cost, material sections
and shadows too. The current Harbor park bench costs 802 near and 334 far
against 164 for reference 1280. Treat that gap as a reason to simplify
repeated parts when revisiting it. Existing Harbor counts are measurements,
not default budgets for new pieces.

## How to repeat the comparison

1. Use the local San Andreas PC EU edition for metadata only. Read the
   [IDE definitions](https://gtamods.com/wiki/Item_Definition) named by
   `data/gta.dat`. Index `objs`, `tobj` and `anim` by numeric ID. Count
   distinct IDs for each case-insensitive TXD name. Keep spelling such as
   `DINNING` when searching the source.
2. Read text [IPL placements](https://gtamods.com/wiki/Item_Placement)
   from that manifest and binary `*_stream*.ipl` entries in the
   [gta3.img archive](https://gtamods.com/wiki/IMG_archive). Count
   [INST records](https://gtamods.com/wiki/INST) for the exact listed
   model ID with zero in the low byte of the interior field. No separate
   LOD IDs, unstreamed mission archives, script spawns or objects built
   into a larger mesh are added to those counts.
3. Group `data/info.zon` boxes by their final label key. Resolve the name
   with `american.gxt`. Count a placement once per key if its origin lies
   in any member box, including lower bounds and excluding upper bounds.
   For peaks, group the matching origins by `floor(x/100), floor(y/100)`.
4. For geometry, look up the IDE model name in `gta3.img` or `gta_int.img`.
   Sum triangle counts in the DFF geometry headers once per geometry.
   Inspect material texture names for reuse. Keep only the measurements
   and design observations in this guide.

## Public-space activity clusters (#61)

Measured more original PC San Andreas DFFs with the local viewer's reader:
`od_vbnet` 62 triangles, `od_pat_hut` 40, `od_pat_hutb` 524,
`dckwrkhut` 152, `parkbench1` 164, `meshfence1_lan` 25,
`cxreffencemsh` 120, `vgsxrefbballnet` 484, and vehicle `forklift` 1,383.
The mesh-fence and volleyball reference use very cheap cutout/card meshes;
Harbor's near/far kits instead model open net ribbons and palisade bars, so
those particular triangle counts are not directly comparable. The forklift
is purely parked scenery, with no imported vehicle behavior. A pergola with
two covered seats is counted as a complete assembly, not compared to a single
bench.

The native beach/dock/park baseline lacked small, readable activity clusters
between its existing paths, containers, individual swing sets and fountains.
Use the [public-space kit](STREET_PROPS.md#public-space-activity-clusters-61)
to supplement those destinations. GTA IV's Middle Park and Firefly Island
and GTA V's recreational waterfront reinforce the distinction between
busy destination pockets and quieter open lawn/sand. We keep recreation and
work groups tied to actual Harbor pathways, leisure sites and loading yards;
we do not replicate Rockstar's landmarks, meshes or textures.
