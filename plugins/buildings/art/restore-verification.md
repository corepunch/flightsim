# Facade restore verification

A clean checkout can build and validate the compact facade library without the authoring archive. For a source replay, the private archive is supplied explicitly to the existing deterministic derivation tool; its verified inputs and all generated files stay in a scratch directory.

## Verified output

The `facade_center.jpg` output was rebuilt twice in separate scratch directories with `plugins/city/tools/textures/derive-archive-photos.py`. Both runs matched the checked-in runtime output byte for byte:

| Item | Authoring master | Runtime output |
| --- | ---: | ---: |
| Raster | 1024 × 1024 | 512 × 512 |
| Encoded bytes | 302,153 | 117,246 |
| SHA-256 | `792f734ec6c386aea6205f2772a0d6b119c46d4753521ac0c0213ccf41031808` | `0276120e02b67ed0da07f89397ac18c74500e2623c9ef81d8121bc977cf838b6` |

The runtime digest agrees with `plugins/buildings/art/runtime-photo-lock.json`. The recipe also checked the calibrated 25 feature regions and five floor-strip mappings against the current catalog, retaining the 1024 × 1024 calibration coordinates while emitting the 512 × 512 raster. Two independent scratch builds produced the same encoded bytes and dimensions.

Replay command (using a verified private archive path supplied locally):

```sh
python3 plugins/city/tools/textures/derive-archive-photos.py \
  /path/to/verified-originals.zip /tmp/facade-replay
```

This command validates the archive’s manifest pins and the current runtime receipt before reporting success. It writes only to the requested new output directory. It does not access Drive or change the checkout.

## Offline hygiene checks

From the repository root, `python3 tools/test_asset_history.py` passed all 11 tests. These cover oversized new blobs, exact path exceptions, private and temporary paths, and transient additions removed by later commits. `python3 tools/check_asset_history.py --base origin/main --head HEAD` passed with zero introduced commits and zero changed blobs for this documentation-only change. The regular checkout and runtime checks do not require the authoring archive.

The broader `plugins/city/tests/check-facade-catalog.py --assets-only` could not finish in this Linux environment because its marquee validation requests a font unavailable here (`OSError: cannot open resource`). The source replay, runtime digest, mapping checks, and asset-history tests above did complete.
