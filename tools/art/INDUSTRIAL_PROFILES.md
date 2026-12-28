# Tactical and Driftline industrial surfaces

Use Speedy’s verified `ts_andromeda` pack for both games. The internal profile
name is `andromeda-wip`. It applies to every local cook, build, review and
comparison. Missing or modified inputs stop staging. The original files,
derived images, bakes and captures are for private development only. Keep
them out of Git, CI artifacts and releases.

Run `python3 -B tools/art/industrial_profile.py` with Pillow installed. This
verifies the 252 source files and prints the prepared surface directory.
An explicit `FLIGHT_ANDROMEDA_SOURCE` selects an original directory or pinned
ZIP. Otherwise the tool checks the private cache, the ignored
`resources/ts_andromeda` in this checkout, then the main checkout for a linked
worktree. Set `FLIGHT_PRIVATE_ASSET_CACHE` to change the cache location outside
the checkout. It defaults to `~/Library/Caches/CorePunch/FlightSimPrivate`.

## Local map builds

Use a matching private bake for each game. A Driftline app needs all six
worlds. Cold Return needs its own sealed bake. Signal Breach binds all nine
decks to the same verified surfaces and validates additional private overrides
when present. The stager rejects stale geometry or mismatched material hashes.

```sh
python3 -B games/driftline/art/build_interiors.py --q3map2 "$Q3MAP2"
python3 -B games/signal-breach/tools/cook_cold_return_bsp.py --q3map2 "$Q3MAP2"
python3 -B tools/art/industrial_profile.py --seal-cold
```

Use `tools/art/industrial_profile.py --dest <bundle>/industrial-surfaces`
through Python to stage the verified palette. The shared bundle phase handles
this for normal builds. Shader role names in the checked-in manifest define
the lookup keys and sampler settings. Historical source credits remain with
the assets they describe.
