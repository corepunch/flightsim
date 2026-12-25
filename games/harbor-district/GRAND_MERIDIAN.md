# Grand Meridian public lobby (local-world prototype)

The hotel uses the shared `corepunch.bsp` WorldLoaderV1. The ordinary generated
City survey retains its physical footprint and existing garage. The original
legal public main door is (-54.5, 110) metres, inward (0,-1). The source survey
checks the standing hull at (-54.5,110.95) against the real public paving,
road and building geometry; the 20 × 26.5 m projected occupied lobby is wholly
inside the original existing hotel and disjoint from all existing garage bays
expanded by 0.4 m. The existing south garage remains at (-70,110). No actual
roads, parking identities, pedestrian graph, mission anchors or city collision
volumes are altered by the lobby metadata.

The normal interaction input at that physical doorway, facing it, loads the
actual BSP only if its renderer, diffuse material set and starting hull validate.
The city simulation and checkpoint owner are retained but paused; exterior
static/dynamic presentation roots are removed and their owner released. There
is no second HWorld. The interior uses Sandbox hull movement and camera collision,
the same Harbor turn/acceleration and distance-driven gait as the city, and the
same validated character library. Reachable authored mission contacts keep their
existing priority. At the physical vestibule exit, the unchanged outdoor
pose/world is restored transactionally. A failed world load never moves the
player or advances the city. Quitting while inside retains the actual previous
exterior mission checkpoint; interior progress is an exploratory local visit,
not a new save namespace.

## Original art / reproduce

```
python3 games/harbor-district/tools/build-grand-meridian.py \
  --q3map2 /path/to/q3map2 --out /tmp/meridian-cook
```

This authors real Q3 architectural brushes and original procedural diffuse JPEGs
(128/256 maximum edge). The compressed vestibule opens onto the double-height
reception, with an actual coffered ceiling, fluted columns, walnut panels,
original marbled paving, woven runner, bronze geometry lettering and opal
chandeliers. Two genuine reception openings lead to the linked gallery; its
left doorway leads to a furnished public lounge. The ordinary collision hull
respects all original trim and real furniture. There is no fake doorway,
interior image or oversized texture.

The pinned ordinary IBSP46 is SHA256
`091e64d0c65f7531a84e896acc487587c7429ed45aec32a14decbc77023fcd16`
(835,416 bytes): 435 original brushes, 2,057 visible surfaces across 11 material
roles, 14 VIS clusters, 1,456 light-grid samples and three RGB baked lightmaps
from four bounces. The exact authored world SHA256 is
`04e6c796598e75fc4ea2bda5c53e1bfeadd6d9f147525b979b8644aaa079fa13`.
The Q3Map2 compiler used was SHA256
`ea431cb72e8f6334ca8c6ee5a7fc954628008d535df0a928bd1aa4c5412cd2d1`;
Pillow 11.3.0, NumPy 2.0.2 and Shapely 2.0.7; two workers, no claim of byte-exact
multithreaded radiosity reproducibility. Only `lobby.bsp` and the eleven actually
visible diffuse rasters ship. The original recipe is the editable source;
unused cook-only emissive/colour rasters are not runtime assets.

The optional `--direct-shadow` uses the existing shared strict Q3 direct-only
fixture extractor. This broad first authored fixture failed its exact invariant
(direct luxel exceeded full baked total at page 0,10,3); its sidecar was rejected,
not clamped. The ordinary map still has correct baked static shadows and the
shared original Driftline moving-character grid matte response; a verified
moving character direct shadow is a separate remaining art task. If a sidecar
is present but invalid, the lobby rejects entry rather than silently pretending
it has genuine dynamic fixture shadows.

## Actual verification status

`make -f games/harbor-district/tests/Checks.mk grand-meridian-review` uses
production manifest/provider, session, collision, renderer and controls. The
native owner-local V7 run validated all 37 profiles and two rigs, drove the actual
public entrance→vestibule→reception→gallery→lounge→exit→restored street through
ordinary input. Each of six commanded indoor destinations and return passed.
The 42,933-byte original outdoor simulation receipt was exactly unchanged from
entry through exit; outdoor tick resumes afterwards. Retired exterior and
interior presentation owners/roots were weak-released after real rendered
frames. The shared native grid-material unit independently passed 257 exact
matte input samples, idempotent native uniform submission and isolated material
ownership checks. The final official full city cook is a separate gate.

**Do not ship yet solely on that lifecycle/visual pass.** One screenshot-mode
native process measured physical footprint 763.627 MB exterior → 695.846 MB
interior → 1,008.355 MB rebuilt exterior, despite actual owner release. The
same-input `--resident` and `--resident-reset` diagnostic route uses completed
real Metal draws and reused targets, without snapshots/readback; it distinguishes
actual process footprint, Metal device allocations, malloc live/allocated,
attached source identities and retained renderer cache. These independent
metrics must not be added as if all separate physical allocations. A renderer
recreation diagnostic is not a production cache-purge policy. The user-facing
world replacement memory and actual host ownership must be proven before merge.
