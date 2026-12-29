# Signal Breach native character assets

## Enemy design and production

1. Study the enemy robots in the Cannon Spike stage packs. When the local
   reference export is available, look in `references/cannon-spike-usa/levels/meshes/`
   and match the materials to the stage's texture pages under `textures/png/`.
   The export's `mesh-index.tsv` and `textures/texture-index.tsv` identify parts,
   triangle counts, and texture sizes. The Titan draws on the angular housings,
   tapered limbs, and broad color panels in the stage meshes. Keep the
   reference export local and ship original or licensed meshes and textures.
2. Block out the silhouette at the game's oblique camera angle. Define the
   actor's footprint, forward axis, ground contacts, and joint pivots before
   building the armor. Use the mesh for big shapes such as the chassis,
   knees, and leg profiles. Put smaller details such as vents, wear, and panel lines in the
   diffuse paint. Check that the player can read the enemy's facing and attack
   pose at gameplay scale.
3. Finish the low-poly mesh and bind pose, then unwrap it. Give important
   visible surfaces enough texel density and put seams along panel boundaries
   or existing facets. Render a paint guide directly from the actual UVs.
   The guide and the painted source must share the same coordinates.
4. Paint the high-resolution diffuse source against that guide. For the Titan,
   the guide was the positional reference for ImageGen and an earlier texture
   study supplied the weathered petrol-blue steel, gray edges, chipped ochre,
   and red optic. Keep the guide's island positions, sizes, and contours fixed.
   Paint slightly past the edges for seam coverage and keep fine details large
   enough to survive the final downsample. Save the finished source separately
   from the packed game atlas.
5. Pack the UV islands and transfer the paint from the high-resolution source.
   Rotate islands to fit and leave padding for mipmaps. If an island is too
   long to pack efficiently, split it at a mesh edge and transfer both halves
   from their original coordinates. Export the updated UVs and the rebaked
   atlas together so the game loads the matched pair.
6. Skin the mesh in its bind pose and exercise the full joint range. Give each
   rigid plate one bone and share weights where flexible parts span a joint.
   Choose baked animation clips for a fixed performance or drive the joints
   from game state when feet need to plant and replant relative to the world.
   Check several simultaneous instances so each deforms independently.

## Enemy lineup

Cold Return uses the Sentry beetle for all twelve defenders. Its mandibles
open to spit and its legs fold under the shell during a fall. At a scale
of 0.64 metres per model unit, the beetle spans 1.38 metres in its bind
pose on a 1.5-metre tile. A mission selects each additional role explicitly;
there is no fallback to a generic Sentry.

| Enemy | Movement | Render class | Triangles |
| --- | --- | --- | ---: |
| Titan | Four-legged ground walker with pointed shin tips | `BreachTitan : BreachArachnid` | 656 |
| Skitter (Scout) | Agile dragonfly with two wing pairs | `BreachDragonfly : BreachFlyingInsect` | 236 |
| Sentry | Venom-spitting beetle with articulated wing covers | `BreachBeetle : BreachFlyingInsect` | 2,112 |
| Roller | Pillbug-inspired rolling shell | `BreachRoller : BreachRollingMonster` | 180 |

The campaign presentation factory recognizes seven original arthropod roles.
The five ground species all walk on **exactly four planted legs**. Distinct near-mouth
claws are attack appendages and never carry weight. The rules decide when a species
is introduced, and specify combat mode, cooldown, AP, range and damage separately.

| Role | Silhouette and motion | Footprint | Body span W × H × L, metres¹ | Tris / joints | Atlas |
|---|---|---:|---|---:|---:|
| Crawler | Compact, ivory-scythe quadruped; fast weak melee | 1×1 | 0.69 × 0.43 × 0.83 | 1,150 / 11 | 128² |
| Lantern | Bioluminescent firefly; ranged support | 1×1 | 0.66 × 0.26 × 0.61 | 532 / 5 | 128² |
| Clamp | Heavier four-leg plated bug; jaw closing melee | 2×2 | 2.10 × 1.07 × 1.97 | 1,240 / 11 | 128² |
| Prism | Tall four-leg stationary artillery; held charge, visible iris and confirmed discharge | 1×1 | 0.80 × 1.02 × 0.76 | 1,194 / 13 | 128² |
| Burrower | Low plate-bodied ambusher; separate jointed serrated shovel claws, no larva | 2×2 | 2.01 × 0.72 × 1.83 | 1,290 / 13 | 128² |
| Harrier | Predatory hornet; four veined wings and close-range dive/sting | 1×1 | 1.30 × 0.34 × 0.83 | 798 / 6 | 128² |
| Regent | Massive four-leg broodguard; six exposed brood capsules, dorsal crown and heavy mandible lunge | 3×3 | 3.18 × 2.31 × 3.09 | 1,582 / 12 | 256² |

¹ Rest bounds at tactical scale, not a second collision shape. Each occupied cell
is **1.5 m**; the wider creatures require the rules to authorize all four or nine
cells from their minimum-X/minimum-Z anchor. Position the art at the centre of
that square. The factory refuses a mismatched declared footprint, including a
single-cell request for the larger Titan, Clamp, Burrower or Regent. The lineup
uses actual sizes rather than scaling every animal to fill a common thumbnail.

All seven packs together are **480,519 bytes**. This is smaller than the previous
six pack total (482,671 bytes), despite adding Crawler. Each contains one indexed,
rigidly skinned mesh and one original sRGB atlas. Original cross-sections use
faceted tapered geometry but shared belt normals, UV islands with mip gutters,
and overlapping body-side coxae with actual upper-leg sockets. Only the largest
3×3 Regent needs 256². There are no donor models, pose sequences or animation clips.

The attack clock consumes the authoritative melee-active flag and configured
contact time; it does not change world position, cause damage or emit projectiles.
Crawler scythes fold and strike; Clamp jaws spread and close; Burrower sweeps its
jointed excavation arms and wrists; Regent braces all four feet and drives its
mandibles forward. Titan's original four-leg chassis thrusts via the same contact
solver, and Roller rolls forward against the floor through contact. Harrier
raises its gaster then dives briefly at close range. Prism stays grounded and
opens its refracting hood while commanded to charge; only the confirmed actual
game discharge calls releaseCast, so a canceled target never fakes a shot.
A per-actor strike clock samples one anticipation/contact/recovery sequence,
with maximum extension at the configured impact. Geometry, atlas and bind data
remain shared; each instance retains its own pose, contacts and reaction clock.

Rebuild the original packages using tools/build-campaign-rigs.py (OpenUSD/Pillow).
The portable asset test checks exact indexed geometry, skin and four ground
supports, coxa-to-pivot attachment, footprint envelope and exposed brood nodules.
See [field guide](../docs/review/campaign-arthropod-field-guide.jpg) and
[actual-metre grid review](../docs/review/campaign-four-leg-grid.jpg). They are
software-rendered rest poses of the real shipped geometry, not gameplay footage.
The native check-campaign-rigs target additionally checks all eleven role
factories, twenty-two independent clones, planted feet, repeated movement and
attack/recovery/impact/death. It captures advance, windup, contact, and recovery
boards via SceneKit/Metal; native test artifacts are retained by CI.

## Titan

`Titan.usdz` contains one original 656-triangle mesh, a 13-joint skeleton, and
a 256 × 256 diffuse atlas. [`build-titan.py`](../tools/build-titan.py) is the
editable source for the mesh, bind pose, weights, and UV layout. Its chassis
and leg plates use rigid weights. Each shin tapers to a single point bound to
its contact joint. The rig uses +Z forward, Y up, and distances in units of
the Titan's collision radius.

| File | Purpose |
| --- | --- |
| [`art/TitanPaint.png`](../art/TitanPaint.png) | 1254 × 1254 paint source in the original UV layout. |
| [`art/TitanUV.png`](../art/TitanUV.png) | Guide for inspecting the final packed UV islands. |
| [`art/TitanAtlas.png`](../art/TitanAtlas.png) | 256 × 256 diffuse texture rebaked from the paint source. |
| [`models/Titan.usdz`](Titan.usdz) | Packaged mesh, skeleton, packed UVs, and matching diffuse atlas. |

The builder reads the fixed coordinates of the original paint layout, splits the long carapace
belt along a facet edge, and packs the new islands with quarter-turn rotation
and two texels of color bleed. The packed islands cover about 58% of the atlas
at 56 texels per model unit. Each destination patch samples
the high-resolution painting in the original UV coordinates. The original
guide used to paint it is in commit `57891e7` at
`games/signal-breach/art/TitanUV.png`.

Run this from the Signal Breach folder with Pillow and the Xcode USD tools:

```sh
python3 tools/build-titan.py --paint art/TitanPaint.png \
  --atlas-output art/TitanAtlas.png --guide art/TitanUV.png --model models/Titan.usdz
```

Each Titan
clones its node hierarchy with its own skinner and gait. The skeleton has
one `Chassis` joint and `Upper_*`, `Lower_*`, and `Foot_*` joints for
each leg. The suffixes are `FL`, `RR`, `FR`, and `RL` in the gait's
diagonal-pair order. [`BreachSpiderGait.m`](../cgame/BreachSpiderGait.m)
keeps planted contacts in world space, solves the knees, and lowers the
chassis during windup. [`BreachArachnid.m`](../cgame/BreachArachnid.m) applies
those poses to the imported bind skeleton and supplies the same joint
positions to the floor shadow renderer.

## Marines

The [squad armor guide](../docs/TACTICS-SOLDIER.md) covers the common skeleton
and the clips used for movement, shooting and hit reactions.

## Check and package

- Inspect the texture on the model at close range and at the gameplay camera
  distance. Check wrapped surfaces and UV seams for misplaced paint, and inspect
  edges at distance for bleed from neighboring islands.
- Watch the enemy walk, stop, turn in place, and wind up an attack. For the
  Titan, look for leg tips that stay planted, stable knees, and a floor
  shadow that follows the moving legs. Inspect two instances in different
  poses to check the skinning after a rig change. Check the flyers' wing arcs
  and shadows, and check shell contact as the Roller changes direction.
- Run `./tools/run-unit-checks.sh` from the repository root. The Titan gait
  checks cover leg lengths, alternating steps, planted contacts, turns,
  windup, and reset. The asset and animation checks above are manual.
- Build the iOS simulator app with `make ios-simulator GAME=signal-breach`.
  The runtime model lives at `games/signal-breach/models/Titan.usdz` inside
  the app bundle, and the authoring files stay in the repository's `art/`
  folder. `xcrun usdzip -l - games/signal-breach/models/Titan.usdz` lists the
  embedded USD geometry and texture. Play an encounter to check the packaged
  asset under the depot's own lighting.
