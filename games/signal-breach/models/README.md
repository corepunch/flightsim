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

The campaign presentation factory also recognizes six original one-cell enemies. It caches
one template per **used** role. Two instances share the immutable mesh and embedded
atlas but never bones, foot contacts, windup, hits or death state.

| Role | Readable shape and motion | Maximum bind-pose span (width × height × length) | Triangles | Joints |
|---|---|---|---:|---:|
| Lantern | Floating bell with an optical well; three suspended vanes flare | 0.60 × 0.54 × 0.61 m | 548 | 4 |
| Clamp | Industrial crab; four planted legs, two closing hooks | 1.04 × 0.43 × 0.87 m | 1,248 | 11 |
| Prism | Fixed tripod; optical crown scans, paired refractors open | 0.70 × 1.29 × 0.62 m | 636 | 4 |
| Burrower | Low wedge with a four-link overlapping articulated tail | 0.50 × 0.28 × 1.21 m | 956 | 5 |
| Harrier | Swept, cambered wings and independent tail rudders | 1.30 × 0.23 × 1.02 m | 276 | 5 |
| Regent | High gold crest, two mantle sails, six planted legs | 1.40 × 1.26 × 0.70 m | 1,204 | 16 |

In each new package a single indexed mesh is rigid-bound to an original skeleton and
samples one 128×128 sRGB atlas. Repeated armor, bevel, tread, stripe and lens
regions reuse matching swatches with a two-texel gutter. The art is authored in
[metres and named pivots](../tools/campaign_rigs.py), not extracted from another
game. Rebuild with Python 3, usd-core 25.11 and Pillow:
`python3 games/signal-breach/tools/build-campaign-rigs.py`.
Run `python3 games/signal-breach/tests/test_campaign_rigs.py` for packed USD
and atlas checks; on macOS, `make -f tools/UnitChecks.mk check-campaign-rigs`
exercises all ten real SceneKit loaders and independent instances. Point
`RIG_PROOF` at an existing directory to capture the moving and attacking lineups
at one scale in 1.5 m cells. These captures test the actor art, not a mission.

Each locomotion class inherits [`BreachMonster`](../cgame/BreachMonster.h)
and uses its common placement and floor shadows. The base rebinds each
cloned mesh to that instance's joints. The concrete classes supply
the motion and silhouette settings for their rig. The [turn rules](../game/BreachTactics.m)
return movement paths and shots for the native actors to play.

[`build-insects.py`](../tools/build-insects.py) contains the meshes and binds
for Skitter, Sentry, and Roller. It shares the USDZ bake, unwrap, and packing
code in [`enemy_mesh.py`](../tools/enemy_mesh.py) with the Titan builder.
Skitter has five joints for the body and two pairs of wings. The Sentry
has thirteen for its body, wings, wing covers, jaws and six legs. The
Roller's single body joint spins according to distance traveled, uses the
posed shell to find its ground height, and settles upright for the windup.

`art/SentryChitin.png` is the Sentry's local 1254 × 1254 diffuse paint master (ignored; not needed by the app build). The checked-in `art/SentryAtlas.png` and `models/Sentry.usdz` are the compact cooked assets. [`sentry_uv.py`](../tools/sentry_uv.py) projects the back,
mantle and head from above in the bind pose. Paint the orange V across
both wing covers in the [overhead guide](../art/SentryUV.png). The right
column holds the wing membrane, leg, fang and belly textures. The old mechanical
`art/SentryPaint.png` remains a source for the trooper studies.
Skitter and Roller use their original `art/<Name>Paint.png` paintings.
All three models embed their 256 × 256 `art/<Name>Atlas.png`.
`--guide` writes the painting layout for Sentry and the packed UV layout
for Skitter and Roller.

Run the following from the Signal Breach folder.

```sh
python3 tools/build-insects.py skitter --paint art/SkitterPaint.png \
  --atlas-output art/SkitterAtlas.png --guide art/SkitterUV.png --model models/Skitter.usdz
python3 tools/build-insects.py sentry --paint art/SentryChitin.png \
  --atlas-output art/SentryAtlas.png --guide art/SentryUV.png --model models/Sentry.usdz
python3 tools/build-insects.py roller --paint art/RollerPaint.png \
  --atlas-output art/RollerAtlas.png --guide art/RollerUV.png --model models/Roller.usdz
```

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
