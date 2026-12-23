# Harbor District characters

The player and nine pedestrian appearances use the painted wardrobe from
the basemesh project. [HWorld](cgame/HWorld.m) rotates the pedestrians.
Pike uses `street` and Ward uses `local`. Appearance keys keep their gameplay
roles and heights. All ten looks use the wardrobe’s male body.

## Character art and atlas

[bind_wardrobe.py](tools/characters/bind_wardrobe.py) selects numbered looks
from `src/character_lineup.py` in basemesh. The reference sheet is
`preview/wardrobe/procedural/lineup.png` in that project.

| Appearance | Look | Clothing | Height |
| --- | ---: | --- | ---: |
| player | 09 | Plaid shirt and jeans | 1.79 m |
| street | 03 | Tiger tee and jeans | 1.83 m |
| local | 08 | Green shirt and jeans | 1.74 m |
| woman | 12 | Orange tee and dark trousers | 1.67 m |
| hoodie | 06 | Blue crew neck and jeans | 1.82 m |
| cruz | 04 | Blue printed shirt and shorts | 1.82 m |
| drew | 07 | Tan suit | 1.82 m |
| hank | 14 | Navy suit | 1.84 m |
| vera | 10 | Green crew neck and light trousers | 1.85 m |
| rico | 16 | Graphic tee and dark jeans | 1.79 m |

Each USDZ contains one skinned `Body` mesh and one sRGB `Body.jpg`.
The cooker crops the selected face, skin, top, bottom and shoe panels, applies
the portrait complexion, adds the sole colours and pads the panel edges.
The player uses 1024 × 1024 and pedestrians use 512 × 512.

Long trouser cuffs join the shoes, and baggy jeans taper at the knees.
Cruz wears shorts with separate shoes. Each hand moves as a single piece
with the wrist, with a continuous finger pad and a separate thumb shape.
For comparison exports, the cooker and validator both accept
`--no-joined-shoes` and `--no-merged-hands`.

## Modeling checklist

- Pick a civilian look in the lineup. Each look needs skin, head, shirt,
  trousers or shorts, shoe uppers and soles.
- Keep the 38-joint wardrobe skeleton, A-pose, joint order and per-vertex
  weights from `src/garment_rig.py`. [The exporter](tools/characters/wardrobe_rig.py)
  preserves the local axes and inverse binds. Spaces in bone names become
  underscores for USD. UV copies share the original weights.
- Keep the reference frame at 1.88 m. [HPeople](cgame/HPeople.m) applies
  the actor's height uniformly at the root and turns +Z forward into the
  game's −Z forward. It clones the skeleton for every actor.
- For a requested review compare the moving shoulders, elbows and wrists
  against the wardrobe preview. Check foot contact through the stride.

## Cook and test

Use Python 3.10 or later, NumPy, Pillow and Apple's `usdcat` and `usdzip`.
Run from the FlightSim root. Supply the basemesh checkout containing the
wardrobe sheets, rig and civilian motion caches. Omit `--policequest` to leave the door
tracks in place. Use `--motions-only` to skip mesh and atlas generation.

```sh
game=games/harbor-district
base="$HOME/Desktop/basemesh"
python3 -B "$game/tools/characters/cook-wardrobe.py" --basemesh "$base" --policequest ../PoliceQuest "$game/data/people"
python3 -B "$game/tests/check-wardrobe.py" --basemesh "$base"
"$game/tests/check.sh" simulation district
```

[The package check](tests/check-wardrobe.py) compares the exported bind
matrices, civilian poses, both runs and the one-shot jump with their source clips. It also checks
the skin, sole heights, seams, loop closure, both door tracks and the
seated pose. Omitting `--basemesh` runs the self-contained package checks.

For requested reviews use `games/harbor-district/tests/check-people-render.sh <output-directory>`
with `--player` for player angles and toe drift, or `--cast` for all nine
pedestrians. Without a flag it checks transitions, culling and reactions
and saves street views and detail sheets. Package with `make macos GAME=harbor-district`.

## Motion and timing

The [civilian exporter](tools/characters/civilian_motion.py) reads the
wardrobe GIF's 34-frame `WALK_civi` and the matching 45-frame `IDLE_stance`
from `walk-cycles.json` and `idle-stance.json` in the basemesh project's
`models/wardrobe/body-comparison` folder. Both use the supplied San Andreas
pedestrian animations. The exporter recovers the 38 world transforms from
the cached skin matrices and writes parent-relative keys at 30 Hz.
Each loop repeats its first pose at the end.

The same exporter reads `run-jump.json`. The player uses `run_player` and
the pedestrians use `run_civi`. Both runs have 22 intervals at 30 Hz.
The jump joins `JUMP_launch`, `JUMP_glide` and `JUMP_land` at keys 5 and 20.
Key 27 ends the landing. The simulation supplies the 40 cm rise during flight.
The [scripted punch](tools/characters/wardrobe_actions.py) also drives the
exchange between Ward and Pike. The [motion metadata](data/people/motions.json)
uses the planted toe speed and left stance phase of each moving take.
[HMotion](cgame/HMotion.m) scales playback to actual movement and height.
Each pedestrian starts at a distinct phase based on its identifier.
The walk and run share a stride clock, so a change of gait can blend at
the same footfall. Each actor has its own playback state.

## Driver entry and exit

[The door cooker](tools/characters/cook-car-entry.py) reads the paired
`getin` frames from PoliceQuest revision `ecfcaee` and solves each limb
at its wardrobe bind length. [The simulation](cgame/HTransition.m) drives
the position, hinge and pose from the same clock. The right entry mirrors
the approach and adds the slide over to the wheel. Both sides end in the
same driving pose. Reversing each complete entry produces the exit clip.
