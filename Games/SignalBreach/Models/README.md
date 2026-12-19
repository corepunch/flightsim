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

The [trooper armor studies](TROOPER-STUDIES.md) apply this approach to the squad.

For rounded shells, pass their side-chart names to `stage(..., smooth_charts=...)`.
The exporter averages face normals by position across UV seams on those
shells. Leave caps, panel boundaries and intentional facets out of the
list. Run `python3 Tools/check-armor-normals.py` from the Signal Breach folder
to check the smoothing, UVs and hard cap boundaries.

## Robot lineup

| Enemy | Movement | Render class | Triangles |
| --- | --- | --- | ---: |
| Titan | Four-legged ground walker with pointed shin tips | `BreachTitan : BreachArachnid` | 656 |
| Skitter (Scout) | Agile dragonfly with two wing pairs | `BreachDragonfly : BreachFlyingInsect` | 236 |
| Sentry | Low-flying beetle with articulated wing covers | `BreachBeetle : BreachFlyingInsect` | 276 |
| Roller | Pillbug-inspired rolling shell | `BreachRoller : BreachRollingMonster` | 180 |

Each locomotion class inherits [`BreachMonster`](../Native/BreachMonster.h)
and uses its common placement and floor shadows. The base rebinds each
cloned mesh to that instance's joints. The concrete classes supply
the motion and silhouette settings for their rig. The [game rules](../Game/BreachRules.m)
choose contact or pulse attacks from the enemy spec. The visuals use position,
heading, movement, and windup from the rules.

[`build-insects.py`](../Tools/build-insects.py) contains the meshes and binds
for Skitter, Sentry, and Roller. It shares the USDZ bake, unwrap, and packing
code in [`enemy_mesh.py`](../Tools/enemy_mesh.py) with the Titan builder. Each
flyer has five joints for the body and its four articulated surfaces. The
Roller's single body joint spins according to distance traveled, uses the
posed shell to find its ground height, and settles upright for the windup.
Rollers appear in sector three and four.

ImageGen painted the chartreuse Scout optics, amber Sentry optics, and violet
Roller optics against the original UV guides. The `Art/<Name>Paint.png` files
retain that paint in the original coordinates. The builder samples those
paintings into the packed 256 × 256 `Art/<Name>Atlas.png` files, adds two
texels of edge bleed, and embeds the same PNGs in the USDZ models.
`--guide` writes the packed UV layout and `--paint-guide` regenerates the
original guide for repainting. Run the following from the Signal Breach folder.

```sh
python3 Tools/build-insects.py skitter --paint Art/SkitterPaint.png \
  --atlas-output Art/SkitterAtlas.png --guide Art/SkitterUV.png --model Models/Skitter.usdz
python3 Tools/build-insects.py sentry --paint Art/SentryPaint.png \
  --atlas-output Art/SentryAtlas.png --guide Art/SentryUV.png --model Models/Sentry.usdz
python3 Tools/build-insects.py roller --paint Art/RollerPaint.png \
  --atlas-output Art/RollerAtlas.png --guide Art/RollerUV.png --model Models/Roller.usdz
```

## Repair Skitter

[SkitterRepairPaint.png](../Art/SkitterRepairPaint.png) is the ImageGen-painted
ivory-and-cobalt variant with cyan optics. It uses the original Skitter paint
layout. The builder packs it at 256 × 256 with the same UVs, mesh and five-joint
rig as the original Skitter. From the Signal Breach folder:

```sh
python3 Tools/build-insects.py skitter --paint Art/SkitterRepairPaint.png \
  --model Models/SkitterRepair.usdz
```

## Explosion debris

[`BreachDebris.m`](../Native/BreachDebris.m) builds rigid, vertex-colored wing,
armor, gear, leg brace, and shell meshes with matte charcoal finishes and
subtle scorched accents. Each robot has its own mix, maximum size, and launch
speed. A burst includes pieces from 30% to 100% of that size, with more chips
than large chunks.
The fragments spin in flight, fall under gravity, and bounce off the depot's
solid geometry before settling and fading.

## Titan

`Titan.usdz` contains one original 656-triangle mesh, a 13-joint skeleton, and
a 256 × 256 diffuse atlas. [`build-titan.py`](../Tools/build-titan.py) is the
editable source for the mesh, bind pose, weights, and UV layout. Its chassis
and leg plates use rigid weights. Each shin tapers to a single point bound to
its contact joint. The rig uses +Z forward, Y up, and distances in units of
the Titan's collision radius.

| File | Purpose |
| --- | --- |
| [`Art/TitanPaint.png`](../Art/TitanPaint.png) | 1254 × 1254 paint source in the original UV layout. |
| [`Art/TitanUV.png`](../Art/TitanUV.png) | Guide for inspecting the final packed UV islands. |
| [`Art/TitanAtlas.png`](../Art/TitanAtlas.png) | 256 × 256 diffuse texture rebaked from the paint source. |
| [`Models/Titan.usdz`](Titan.usdz) | Packaged mesh, skeleton, packed UVs, and matching diffuse atlas. |

The builder reads the fixed coordinates of the original paint layout, splits the long carapace
belt along a facet edge, and packs the new islands with quarter-turn rotation
and two texels of color bleed. The packed islands cover about 58% of the atlas
at 56 texels per model unit. Each destination patch samples
the high-resolution painting in the original UV coordinates. The original
guide used to paint it is in commit `57891e7` at
`Games/SignalBreach/Art/TitanUV.png`.

Run this from the Signal Breach folder with Pillow and the Xcode USD tools:

```sh
python3 Tools/build-titan.py --paint Art/TitanPaint.png \
  --atlas-output Art/TitanAtlas.png --guide Art/TitanUV.png --model Models/Titan.usdz
```

[`BreachMode.m`](../Native/BreachMode.m) loads the model once. Each Titan
clones its node hierarchy with its own skinner and gait. The skeleton has
one `Chassis` joint and `Upper_*`, `Lower_*`, and `Foot_*` joints for
each leg. The suffixes are `FL`, `RR`, `FR`, and `RL` in the gait's
diagonal-pair order. [`BreachSpiderGait.m`](../Native/BreachSpiderGait.m)
keeps planted contacts in world space, solves the knees, and lowers the
chassis during windup. [`BreachArachnid.m`](../Native/BreachArachnid.m) applies
those poses to the imported bind skeleton and supplies the same joint
positions to the floor shadow renderer.

Keep the actor's radius, health, attack timing, and spawn behavior in
[`BreachRules.m`](../Game/BreachRules.m). The native view uses those facts
to size the model and pose it. Spawn and render a new enemy through
`BreachMode` so it uses the usual actor lifecycle.

## USDZ export for the soldier

The soldier uses [Quaternius's SWAT model](https://poly.pizza/m/Btfn3G5Xv4)
under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). Save the
[original GLB](https://static.poly.pizza/713f6535-f4f3-4367-a4c6-ced126ae0936.glb)
as `swat.glb`, then run:

```bash
blender -b --factory-startup --python-exit-code 1 \
  --python Tools/export-characters.py -- /path/to/originals Models
xcrun swift Tools/check-character-models.swift Models
```

The smoke check needs access to a macOS Metal device for offscreen rendering.
It verifies the four imported robot rigs and their diffuse textures. It also
checks the soldier's three clips, clone skinning, independent animation
players, and movement of the soldier's arm and legs.

The imported soldier model uses **Y up, –Z forward**, with its feet near
local y = 0. All three clips share the same skeleton. The runtime clones the
`soldier-idle.usdz` scene and owns an animation player per clone. The
soldier's separately skinned head, chest, legs, and feet share one
`Armature`, and held props follow its `Wrist_R` node.

## Check and package

- Inspect the texture on the model at close range and at the gameplay camera
  distance. Check wrapped surfaces and UV seams for misplaced paint, and inspect
  edges at distance for bleed from neighboring islands.
- Watch the enemy walk, stop, turn in place, and wind up an attack. For the
  Titan, look for leg tips that stay planted, stable knees, and a floor
  shadow that follows the moving legs. Inspect two instances in different
  poses to check the skinning after a rig change. Check the flyers' wing arcs
  and shadows, and check shell contact as the Roller changes direction.
- Run `./Tools/run-unit-checks.sh` from the repository root. The Titan gait
  checks cover leg lengths, alternating steps, planted contacts, turns,
  windup, and reset. The asset and animation checks above are manual.
- Build the iOS simulator app with `make ios-simulator GAME=SignalBreach`.
  The runtime model lives at `Games/SignalBreach/Models/Titan.usdz` inside
  the app bundle, and the authoring files stay in the repository's `Art/`
  folder. `xcrun usdzip -l - Games/SignalBreach/Models/Titan.usdz` lists the
  embedded USD geometry and texture. Play an encounter to check the packaged
  asset under the depot's own lighting.
