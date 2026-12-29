# Approved local animation inputs

The owner supplied seven animation-only exports. Harbor uses Walking
(`walk-male`) for the male family and Unarmed Walk Forward (`walk`) for
the female family. The offline cooker uses Female Idle as the standing
reference for the latter. The precise catalogue names, original revision and
SHA-256 hashes are recorded in [sources.json](sources.json). The original
travel metadata is retained in [motions.json](motions.json) for the source
stride counts. The cooker measures final footfall speeds after the offline
conversion to the 38-joint wardrobe skeleton.

[Adobe's Mixamo FAQ](https://helpx.adobe.com/creative-cloud/faq/mixamo-faq.html)
describes royalty-free use of its characters and motion in video games. This
is not CC0/public-domain art. Keep the approved standalone source exports in
the ignored `cache/` folder; they are not app resources or newly published
raw inputs in this public repository. Only the converted wardrobe motion
tracks needed by Harbor's runtime are in the game data.

For an existing local project checkout, recover the original approved
exports from the owner's previously saved copies. The names and byte hashes
must match `sources.json`. The precise previous project revision is recorded
there as a local recovery reference; if it is already present in an authorized
local clone, for example:

```sh
cd games/harbor-district/tools/characters/mixamo
mkdir -p cache
for file in mixamo-idle-male.usdz mixamo-walk-male.usdz mixamo-run-male.usdz \
            mixamo-idle-female.usdz mixamo-walk.usdz mixamo-run-female.usdz mixamo-jump.usdz; do
  git show 6f8c6a0fc730ad67c0a6f2c45b56875485bfb390:games/harbor-district/data/people/$file > cache/$file
done
```

The converter validates the local input hashes before consuming them. Do not
replace the files with similarly named but differently sampled takes without
updating the catalogue, validating the source licence and rerunning the
actual gait/ground-contact checks. No San Andreas motion caches are used for
shipping locomotion. The original source-game study cache remains outside
FlightSim in the user's own research workspace.
