# Harbor District characters

[The game manifest](data/people/motions.json) lists 23 playable and street appearances.
Clay is the player, Ocean represents Ward and Blazer represents Pike. The 22
non-player appearances form the civilian pool. Story IDs and saved positions
are independent of these visual profiles.

## Character art and atlas

Run `make characters` from the engine root to regenerate the complete roster.
The default source is `~/Desktop/basemesh`. Set `BASEMESH_ROOT` to use another
local installation with the game recipes, artwork and authorized motion sources.
The build uses uv, BaseMesh's pinned Python requirements, its native toolchain,
and the macOS USD utilities. Keep private source art, FBXs and generated
USDZs local. A fresh Harbor build prepares missing assets automatically.

[The cooker](tools/characters/cook-wardrobe.py) builds the male, female and
lookbook designs together in a fresh directory. It reads the 256-pixel game
exports, matches each inverse bind to the corresponding family and checks
the bind and file digests of the authored vehicle and punch actions. All
parts of an outfit share one mesh, material and embedded PNG atlas. The
cooker compares the completed files against their inputs before installation.

## Modeling checklist

- Edit the body, face, clothing and weights in BaseMesh. Use its shared section
  loops for seams and its native family bind for both the skin and the actions.
- In BaseMesh's `config/wardrobe.json`, `headScale` applies to the skull and
  rigid headwear together. A group can specify `headScale` of 1 to keep the
  authored dimensions. Other groups inherit the wardrobe scale.
- A group with multiple head meshes maps each profile to a BaseMesh head ID
  in `heads`. The importer checks the receipt against that source's digest
  before portrait and skull variations. Profiles without a mapping share
  their family's default head. An incomplete mapping fails the build.
- The female group uses WFYRI for Patrol, Rose and Sage and WFYJG for
  Island and Ivory. Both use the original dimensions (`headScale` of 1)
  and the Harbor portrait atlas. Store the prepared `wfyri.plist` and
  `wfyjg.plist` meshes in BaseMesh's local `.local/harbor-district/heads/`
  directory alongside `male.plist`.
- Count the complete outfit including hair, hands, shoes and accessories. The
  limit is 1,500 triangles and three normalized nonzero weights per vertex.
  Use rigid regions and two influences at joints where the shape permits.
- Keep seam duplicates coincident and identically weighted. Preserve atlas
  alpha on overlays. Inspect shoulders, wrists, hems and soles in motion.
- Use the independent male and female idle, walk and run takes. The packed
  rigs retain the 42 weighted joints and their hierarchy. Their source clocks,
  bind axes, joint translations and body proportions stay in native metres.
- Register story roles in the cooker. All other profiles join the street pool.
  Recheck the fitted vehicle catalog when a mesh, clip or cabin changes.

## Movement and seats

[HMotionSet](cgame/HMotion.m) resolves each appearance to its family. Walk and
run speed use the recorded travel per cycle, duration, stance phase and stride
count. The engine plays vehicle entry in reverse for exit. Door tracks in
`car-entry.json` and `car-entry-right.json` control the actor's position
against the car's hinges and seat. The family clips supply the body pose.

[Cabin fitting](tools/characters/fit_vehicle_cast.py) samples the actual
skinned head through both doors at keys and half-frames. It checks clearance
against the vehicle roof and measures the seated hands against the wheel.
[Vehicle assignments](data/people/vehicle-motion.json) list eligible drivers
and passengers for each car. A passenger only needs the seated check.

## Verification

The full cook runs [the exported asset comparison](tests/check-wardrobe.py).
For a standalone check, use a Python environment with NumPy and Pillow.
Run these commands from the engine root.

```sh
game=games/harbor-district
python3 -B "$game/tests/check-wardrobe.py"
"$game/tests/check.sh" simulation district playthrough
```

For a requested roster sheet, run the native character review with Metal.

```sh
out=$(mktemp -d)
bash games/harbor-district/tests/build-review.sh "$out" CharacterReview
"$out/review" "$out" --sheet
```

The review writes `roster.png` using the game's skinned actors, idle clips
and role assignments at a common camera scale.
