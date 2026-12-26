# Stock animation SKL1 cooker

Install the pinned USD Python package alongside the character tool dependencies:

```sh
python3 -m pip install usd-core==26.11
python3 tools/characters/cook_stock_tracks.py source.usdz output.skl
```

The batch form scans a directory of USDZ files, skips only archives without skeletons and animations, and writes one `<stem>.skl` per motion. An archive containing only one of those types or multiple skeletons or animations is rejected.

```sh
python3 tools/characters/cook_stock_tracks.py games/harbor-district/data/people /tmp/cooked-stock --batch
```

The cooker accepts self-contained USDZ sources with one ordered joint hierarchy and one frame per timecode starting at zero. It rejects parent gaps, non-unit authored scales, blend shapes, unsupported channel layouts, non-finite values, invalid quaternions, and unsupported rates or dimensions. The SKL1 output embeds the SHA256 of the exact source archive. Its decoder checks the complete layout and the cook compares every decoded float32 sample bit-for-bit with the samples it read from USD.

Focused test:

```sh
python3 -m unittest discover -s tools/characters -p test_cook_stock_tracks.py
```
