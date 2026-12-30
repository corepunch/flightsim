# Offline ANT checks

Inspect a locally supplied, readable PS3 bank without mounting the disc or writing extracted assets. This tool is independent of every game target. Keep the image, banks and any private captures outside the source tree.

## Usage

Run from the repository root with Python 3.9 or later. The default tests use generated data only.

```sh
python3 -B -m unittest discover -s tools/animation/ant
python3 -B tools/animation/ant/inspect_ant.py /path/to/bank.cba
python3 -B tools/animation/ant/inspect_ant.py --list /path/to/be_gp.big
python3 -B tools/animation/ant/inspect_ant.py --native --decode /path/to/game.iso
```

The optional reference test uses the complete US Fight Night Champion PS3 build BLUS30608, supplied as a local image or its gameplay archive. It needs macOS, Clang and the standard SDK. It runs outside the quick suite.

```sh
FNC_BLUS30608=/path/to/game.iso python3 -B -m unittest discover -s tools/animation/ant
```

## Play local Fight Night clips on Harbor's test floor

On macOS, supply a readable Fight Night Champion PS3 disc image or its complete gameplay BIG. The [preview tool](preview.py) builds the [test-only player](../../../games/harbor-district/tests/LocomotionClips.m) and pipes samples directly to it. No bank, motion file or clip decoder enters the game bundle. The game and the ordinary `locomotion-play` target keep their existing procedural controller.

```sh
python3 -B tools/animation/ant/preview.py /path/to/game.iso
python3 -B tools/animation/ant/preview.py /path/to/game.iso --clip fn5_ref_Loco_Slow_D1 --view side
python3 -B tools/animation/ant/preview.py /path/to/game.iso --check > /tmp/patrol-contacts.csv
python3 -B tools/animation/ant/preview.py /path/to/game.iso --view front --movie /tmp/patrol-front.mp4
```

The nine default takes cover referee idle and walk, boxing guard, forward and lateral steps, pivot, weave, straight and hook. Each cut starts a separate take. Repeated cycles carry the terminal trajectory displacement forward. Choose up to nine absolute VBR or VBR2 body clips at 60 Hz with repeated `--clip` arguments. The reader needs both calibrated rigs and the source T pose. Partial tracks, additive poses, other clocks and arbitrary layered controllers fall outside this playback path.

| Control | Action |
| --- | --- |
| 1–9, L | Select a take, toggle looping |
| Space, left and right arrows, S | Pause, step individual frames, toggle quarter speed |
| Tab, V | Switch between the pair and each officer, cycle fixed views |
| Drag, scroll, R | Orbit, zoom, reset the current take and camera |
| G | Switch between the measured sole correction and the original scaled vertical curve |

Use `--source-height` to start either preview, record a movie or run the shoe checks with the original scaled vertical curve. A negative clearance means the skinned sole passed through the floor. Grounding and source height share the same rotations and horizontal travel.

[Pose reconstruction](pose.py) reads named scale, rotation and translation defaults, traverses the actual parent chain and applies local clip rotations. The boxer and referee use separate hand hierarchies. Tagged single-body sequences with two unwarped hand layers use their authored bounds, scales and overlapping relaxed and tense poses. The observed type-3 overlap is approximated with shortest-path normalized interpolation. The optional Fight Night test checks all 13 marked joints at four events in each of two punches, including fractional times, with limits of 1° and 0.015 source units.

The preview converts world rotations into changes from the authored calibration pose, combines the shorter target spine and neck chains, and shares the glove flexion channels across the four bare fingers. A little-endian `LCP1` pipe carries the named channel map and a single set of samples for both officers. Each sample has five float32 values for planar travel and hip displacement in leg lengths, then signed normalized 16-bit XYZW rotations. The player rotates bind offsets and preserves the proportions of each officer. It does not evaluate the original game's full controller, hand physics or foot IK.

The default grounded view moves the whole mesh vertically by the lowest skinned shoe point each frame. It preserves horizontal travel and joint angles. Use G when assessing airborne frames. The headless check validates both posed rigs and the rendered vertices. Its CSV reports joint positions and foot clearances in metres, with positive Z forward and the side-by-side presentation offsets omitted. The `support` column is the signed shoe height before correction. Each shoe's heel and toe regions are assigned once in the bind pose and tracked through deformation. For each region, the appended `*Step` column measures horizontal travel in metres of the previous frame’s lowest skinned vertex. It is zero at the start of a take. Compare travel with clearance to distinguish a moving shoe near the floor from a stationary plant.

## Play local NBA Live 08 movement

Use a readable local PS3 ISO or its complete `data3.big`. The [NBA inspector](nba.py) checks BIG4, RefPack and the EBO v23 asset tables against the split bank and XML indexes. The [body decoder](ebo.py) uses the combined banks. The native player, controls, shader, cameras and shoe checks are shared with the Fight Night preview.

```sh
python3 -B tools/animation/ant/nba.py /path/to/nba-live-08.iso --list
python3 -B tools/animation/ant/preview.py /path/to/nba-live-08.iso --nba --view side
python3 -B tools/animation/ant/preview.py /path/to/nba-live-08.iso --nba --source-height --view side --movie /tmp/nba-height.mp4
python3 -B tools/animation/ant/preview.py /path/to/nba-live-08.iso --nba --clip mg_referee0walk --clip mg_defuprightpivot90l
python3 -B tools/animation/ant/preview.py /path/to/nba-live-08.iso --nba --check > /tmp/nba-contacts.csv
NBALIVE08=/path/to/nba-live-08.iso python3 -B -m unittest discover -s tools/animation/ant
```

| Key | Motion | Source | 60 Hz review interval |
| --- | --- | --- | --- |
| 1 | Referee walk | `mg_referee0walk` | 3 cycles |
| 2 | Turn, brake and stop | `cp_walkon_01` | 256–480 |
| 3 | 90° left pivot | `mg_defuprightpivot90l` | 0–34 |
| 4 | 180° right pivot | `mg_defuprightpivot180r` | 0–42 |
| 5–7 | Slow, brisk and lateral defense | `mg_defupright0walkslow`, `mg_defupright0walkfast`, `mg_defupright270walkslow` | 2 cycles each |
| 8 | Walk away | `cp_walkoff_01` | 0–128 |
| 9 | Referee idle | `mg_refstandidle` | 0–120 |

Takes 2 and 8 come from `createplayer`. The rest come from `newlocomotion`. The stop is continuous motion from the entrance sequence, including its turn. The final bound supplies the endpoint for interpolation and loop travel. Use `--clip` for the whole source take. Use `--movie output.mp4` for a silent recording. Keep source banks, motion data and recordings private.

The reader resolves the parent hierarchy, bind transforms and 178 named AnimRig channels from `common`. The 69 vector channels account for 207 of the 316 scalar or quaternion slots. The body is big endian with a little-endian catalog. Each differential block begins with an absolute key and holds up to seven deltas. Rotation components use 12 bits at anchors and 6 bits for deltas. The decoder estimates quantized deltas at the cell centre and interpolates sparse times at the controller clock. Playback reads the required joints and, for the optional foot solver, the eight contact curves. The original controller code, ball interactions and hand-only overlays stay outside the preview.

The opt-in test decodes the patrol joint chains across 524 full-body clips and compares both ankles with separate effector poses and foot/toe heights at 800 stored samples from the nine takes. Acceptance limits are 0.8% of source leg length for ankle position, 1.25° for orientation and 0.6% of leg length for height. These checks cover source reconstruction. Shoe shape, bind pose and limb proportions can still change ground contact on a target rig.

### Follow the runtime foot bindings

`nba.py --foot-ik` follows the player’s rig operator stack in `common.ebo`. Each entry points at an operator, a list of DOF indices and corresponding byte offsets. The reader resolves matrix-array offsets against the skeleton and leaves unknown tokens numeric. The order below is one-based in the 34-entry PS3 stack.

| Entry | Observed bindings |
| --- | --- |
| 11 | `IkRigToHIkRig` references the auxiliary ankle transforms, ankle and foot effectors, local toes and global feet. |
| 18–19 | `Footplantpre_Left` and `Footplantpre_Right` bind each `Foot.vel` / `Foot.height` pair to the ankle effector and each `ToeBase.vel` / `ToeBase.height` pair to the foot effector. Each patch has a planted flag, weight, transform and delta translation. Both sides also bind the upper leg, trajectory scale, reach modifier and jump state. |
| 20–21, 27–28 | Contact and interaction operators share the foot effectors. |
| 29 | `HumanIK` references the local and global matrix buffers. |
| 30–31 | Each post pass binds the current and previous planted flags, weights, stored transforms, solved global foot and toe matrices and `DeltaTime`. |

The pre records contain the same four unlabelled floats on both sides (0.432, 0.172, 0.1, 3). The post records both contain 12. The adapter interprets the first three as ankle and toe height limits and a speed scale. The reference heights are about 0.398 and 0.132. Neither the meanings of 3 and 12 nor the blend, reach or HumanIK equations can be established from these bindings. The shared solver uses its own rules. A hips delta channel exists, but the inspected stack does not bind it directly.

The reference check compares 1,560 velocity samples with forward displacement over one authored interval. RMS error is 0.30% of leg length, versus 1.42% for the preceding interval and 3.39% for a single render tick. The adapter therefore scales travel by the 30 Hz source clock even when interpolating at 60 Hz.

### Review both officers with foot IK

```sh
python3 -B tools/animation/ant/nba.py /path/to/nba-live-08.iso --foot-ik
python3 -B tools/animation/ant/preview.py /path/to/nba-live-08.iso --nba --foot-ik --view side
python3 -B tools/animation/ant/preview.py /path/to/nba-live-08.iso --nba --foot-ik --play
python3 -B tools/animation/ant/preview.py /path/to/nba-live-08.iso --nba --foot-ik --play-check
```

`--play` opens an interactive course on the defensive walk set. WASD chooses a direction relative to the camera. The actor keeps one step phase and blends the two nearest authored cycles, while the facing eases toward the stick. A stick change past about 72° plays a captured 90° or 180° pivot and then walks along the new facing. Releasing the stick blends to idle and brings travel to a stop over 0.30 seconds. The negative travel angles are X-mirrored copies of the authored positive angles. Drag to orbit, scroll to zoom, 1–4 selects the flat floor, stairs, ramp and platforms, Tab switches officer, and R resets.

The solver samples support at the heel and toe and checks the calibrated sole probes against terrain. `--play-check` walks both officers in each direction across stairs and ramps at the forward walk's speed, measures the skinned shoes against the terrain and reports contact gap and movement. It returns failure if any shoe vertex penetrates more than 5 mm. On this walk the male heel passes through a stair lip: both stair directions reach 63.970 mm of penetration at frame 212. The ramp stays within 0.000 mm for the male and 0.002 mm for the female, and the female stairs stay within 0.001 mm. The largest strongly locked contact gap was 120.090 mm on the female stairs, where a locked sole sits on the other tread, and the largest per-frame movement of a strongly locked sole point was 2.090 mm on the male stairs. Surface sampling does not check swept collisions against stair risers.

Pause with Space and use the arrow keys to step. **I** toggles the [shared contact solve](../../../plugins/locomotion/client/FootPlant.m) at the current frame. The raw pose retains scaled source height. Both modes skip the older whole-mesh alignment. Forward skips consume intermediate contact samples. A backward seek, take change or mode switch rebuilds the contact history from the first tick. **G** is available only in the older player mode.

For a matched A/B use `--nba --source-height` and `--nba --foot-ik` with the same take, view and `--movie` or `--check` options. Each default run covers 1,114 ticks. The check adds the X coordinate of each measured point, camera focus X/Z and both knee positions. The IK run also reports four horizontal lock weights. A low turning foot can be touching the floor and still have zero horizontal lock. The check compares the final sequential pose and weights against a seek and an off/on toggle for every take.

The optional little-endian `LCP2` stream adds three float32 limits after the joint map per clip. Each frame appends four pairs in left ankle, left toe, right ankle, right toe order. Each pair holds signed height above that joint’s bind height in 1/8192 leg lengths and unsigned speed in 1/1024 leg lengths per second. Both officers read the same 16 bytes per tick and keep separate mutable plant histories. The default `LCP1` layout is unchanged.

## What is checked

- [Source](source.py) reads Joliet directory entries for `PS3_GAME/USRDIR/databigs/ps3/be_gp.big`, an EB version 3 directory and the version 2 chunkzip blocks. A standalone CBA can already be expanded. Each bank is processed in memory.
- [Stream](stream.py) uses the big-endian `ANTSTM3b` envelope, `ANTREF2b` field descriptors and `ANTDAT4b` records. The schema gives field offsets and array types. Embedded object bodies are relative to the embedded header. Array addresses refer to the enclosing data chunk. Unknown layouts are outside the verified scope.
- [Inventory](inspect_ant.py) checks clip references, track endpoints, hierarchy and channel lengths, contacts, transitions, layer counts, synchronization markers and masks. Cross-bank clip and sync targets are reported separately. An isolated bank can legitimately lack its rig or the clips behind a proxy.
- With `--native`, [the local harness](native.py) compiles [the shared flow evaluator](../../../plugins/locomotion/client/Flow.m) into a temporary library. It projects the ordered transitions, destination conditions and branch windows into independent Boolean inputs. It compares native selection against an independent traversal using sets. It exhausts the relevant combinations for each source state through 17 inputs, including the complete locomotion graph, and samples larger graphs. It checks sync tracks in both directions, including duplicate markers, and applies both layer operations to synthetic values with each real mask.
- With `--decode`, [the validator](validate.py) makes a second pass. It resolves slot layouts and channel indices across banks. It checks the [VBR and VBR2](vbr.py) and [DCT](dct.py) coefficient streams in eight-key windows, finite values and rotation lengths before normalization. The single observed raw layout contains one rotation, two vectors and one scalar, padded to 16 floats per key. Its target is a procedural camera.
- A `BoneSeqMarkersTag` contains sparse event samples. The validator follows the actor to its body track and compares decoded pelvis motion to the hip markers. It accounts for sequence bounds, scale, trim, relative trajectory yaw and sequence translation. Position errors are in original source coordinates. Repeated records in different banks count separately.

## Scope of the comparison

The [Harbor controller](../../../plugins/locomotion/client/Controller.m) uses original transitions, masks and procedural pose generation. The private checks exercise the shared routing, synchronization and scalar blending rules. They do not execute EA gameplay code. Signal production, branch-window scheduling, clip authoring, full actor layering, IK targets and every source joint have not been independently reproduced. The pose comparison covers the hips of tagged body sequences. A unit quaternion alone cannot prove that a joint is bound correctly.

The reference test requires the measured build's bank, clip, route, mask, block and comparison counts. It also checks that all requested targets resolve and that the worst hip discrepancy stays below 2° and 0.025 source units. Those are regression limits for this dataset.

## Technical references

[EA's MMA engineering diary](https://mcvuk.com/development-news/ea-diaries-how-we-built-mma/) describes the controller, layering and contact workflow. The [PS3 marker reader](https://github.com/zeljkovranjes/humanoid-retargeter/blob/main/Code/HumanoidRetargeter/Core/Formats/Ant/AntStream.cs) helped identify which data warranted a separate marker check. [Football Tackle Lab's format notes](https://github.com/rblaurent/football-tackle-lab/blob/main/docs/FORMATS.md) and the [FIFA 17 VBR](https://github.com/sadistaaa14-sketch/Frosty-Toolsuite-FIFA-17-edition/blob/8a9868a5649aa5b296b1c6e66c7c583469d7a017/FrostyAnimationEditor/Core/Anim/VbrClip.cs) and [DCT](https://github.com/sadistaaa14-sketch/Frosty-Toolsuite-FIFA-17-edition/blob/8a9868a5649aa5b296b1c6e66c7c583469d7a017/FrostyAnimationEditor/Core/Anim/DctClip.cs) readers informed the coefficient interpretation and transform mathematics. The Python readers use the observed PS3 layouts, including the two-byte VBR block header, centered ranges and overlapping final windows. No external decoder, SDK or game package is installed or bundled.
