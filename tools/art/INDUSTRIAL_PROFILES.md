# Industry surface profiles

The default `cc0` profile stages the checked-in, hash-verified photographic palette and the checked-in clean game BSP. No private sources, credentials, Pillow or network access are needed. Both captures and games use the `industrial-surfaces/materials.json` roles; game code does not branch on which palette is present.

For **local noncommercial WIP**, set `FLIGHT_PRIVATE_DEVELOPMENT=1`. This selects `andromeda-wip` by default. Keep `FLIGHT_PRIVATE_ASSET_CACHE` outside the checkout. Point `FLIGHT_ANDROMEDA_SOURCE` at the owner's original ZIP from the working-materials library or extracted `ts_andromeda` folder. A ZIP must match the pinned original before extraction. It is unpacked once into `$FLIGHT_PRIVATE_ASSET_CACHE/andromeda-wip/ts_andromeda`. The authoring pack is verified against all 252 original files before reuse; no importer downloads any private file. The release guard disallows an archive or release configuration. Never commit the originals, generated WIP surfaces, or a WIP-baked BSP.

Run `python3 -B tools/art/industrial_profile.py` to prepare a role-equivalent local palette. A WIP stage needs its *own* bakes: Driftline's `games/driftline/art/build_interiors.py --q3map2 /path/to/q3map2` writes all six to the expected private cache. For Signal Breach, cook with `games/signal-breach/tools/cook_cold_return_bsp.py --surfaces <private-registry> --work <private-workdir> --out <cache>/andromeda-wip/cooked/signal-breach/environment/cold-return`, then run `tools/art/industrial_profile.py --seal-cold` via Python with the same environment. The stager rejects stale geometry, role data, unlit BSPs and unbound private outputs.

For Signal Breach working builds, use the Andromeda pack for all nine environments. The private material atlas, per-level bindings and emission masks come only from the verified pack. The stager removes old per-level surface copies, keeps the gameplay and shader keys, and pins the exact diffuse and emission files at load. Overrides for lighting are separate. A sealed Cold Return bake is required. Other maps keep their compiled lightmaps until a private bake exists. An incomplete or stale override fails staging. Refresh previous private bakes after the prop atlas change.

```sh
export FLIGHT_PRIVATE_DEVELOPMENT=1 FLIGHT_SURFACE_PROFILE=andromeda-wip
export FLIGHT_PRIVATE_ASSET_CACHE="$HOME/Library/Caches/CorePunch/FlightSimPrivate"
export FLIGHT_ANDROMEDA_SOURCE="/path/to/ts_andromeda-local-source-v1.zip"
art=$(python3 -B tools/art/industrial_profile.py)
cache="$FLIGHT_PRIVATE_ASSET_CACHE/andromeda-wip"
python3 -B games/signal-breach/tools/cook_cold_return_bsp.py --q3map2 "$Q3MAP2" --surfaces "$art" --out "$cache/cooked/signal-breach/environment/cold-return"
python3 -B tools/art/industrial_profile.py --seal-cold
python3 -B games/signal-breach/tools/cook_campaign.py --q3map2 "$Q3MAP2" outer-habitat
make macos GAME=signal-breach
```

To restore the public build, unset `FLIGHT_PRIVATE_DEVELOPMENT`, `FLIGHT_ANDROMEDA_SOURCE` and `FLIGHT_SURFACE_PROFILE` and rebuild. Even when the private folder is present, the release stager replaces stale map bytes, removes private receipts, and verifies all commercial color and emission maps, including both magenta light maps. The local-only receipt is not a license grant.
