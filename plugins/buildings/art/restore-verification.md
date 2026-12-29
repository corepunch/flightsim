# Facade restore verification

A clean checkout can build and validate the compact facade library without the authoring archive. For a source replay, the private archive is supplied explicitly to the existing deterministic derivation tool; its verified inputs and all generated files stay in a scratch directory.

## Verified output

Two independent runs of `plugins/city/tools/textures/derive-archive-photos.py` reproduced the checked-in `facade_center.jpg` byte for byte. A further replay matched all 21 runtime JPEGs and the full catalog. The verification used Python 3.12.14, Pillow 11.3.0 and libjpeg-turbo 3.1.1.

| Item | Authoring master | Runtime output |
| --- | ---: | ---: |
| Raster | 1024 × 1024 | 512 × 512 |
| Encoded bytes | 302,153 | 117,246 |
| SHA-256 | `792f734ec6c386aea6205f2772a0d6b119c46d4753521ac0c0213ccf41031808` | `0276120e02b67ed0da07f89397ac18c74500e2623c9ef81d8121bc977cf838b6` |

The runtime digest agrees with `plugins/buildings/art/runtime-photo-lock.json`. The recipe also checked the calibrated 25 feature regions and five floor-strip mappings against the current catalog, retaining the 1024 × 1024 calibration coordinates while emitting the 512 × 512 raster. The recipe resamples with Lanczos, then writes a quality 94 JPEG with 4:4:4 chroma sampling and optimization disabled.

Run from the repository root with the archive path supplied locally. The output directory must be new.

```sh
python3 -B plugins/city/tools/textures/derive-archive-photos.py \
  "$ARCHIVE" "$SCRATCH/facade-replay"
cmp plugins/buildings/textures/facade_center.jpg \
  "$SCRATCH/facade-replay/plugins/buildings/textures/facade_center.jpg"
cmp plugins/buildings/textures/catalog.json \
  "$SCRATCH/facade-replay/plugins/buildings/textures/catalog.json"
```

This command validates the archive’s manifest pins and the current runtime receipt before reporting success. It writes only to the requested new output directory. It does not access Drive or change the checkout.

## Offline hygiene checks

Run `python3 tools/test_asset_history.py` and `python3 tools/check_asset_history.py --base origin/main --head HEAD` before publishing. The 11 policy tests cover oversized new blobs, exact path exceptions, private and temporary paths, and transient additions removed by later commits. The branch check needs a base that precedes the changes under test.

On a Mac with the marquee fonts installed, run `python3 -B plugins/city/tests/check-facade-catalog.py --assets-only` from a clean checkout. The Harbor CI asset job runs this check against the compact library without the private archive.
