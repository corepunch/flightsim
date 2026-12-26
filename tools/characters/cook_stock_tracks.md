# Stock animation SKL1 cooker

Run with the offline USD Python environment available:

```sh
PYTHONPATH=/tmp/rig217-usd /workspace/cityenv/bin/python tools/characters/cook_stock_tracks.py source.usdz output.skl
```

The batch form scans a directory of USDZ files, skips archives without exactly one skeleton and animation, and writes one `<stem>.skl` per motion:

```sh
PYTHONPATH=/tmp/rig217-usd /workspace/cityenv/bin/python tools/characters/cook_stock_tracks.py games/harbor-district/data/people /tmp/cooked-stock --batch
```

The cooker accepts one ordered joint hierarchy with uniform translation and rotation samples starting at timecode zero. It rejects non-unit authored scales, unsupported channel layouts, non-finite values, invalid quaternions, and unsupported rates or dimensions. The SKL1 output embeds the SHA256 of the exact source archive. Its decoder checks the complete layout and the cook compares every decoded float32 sample bit-for-bit with the samples it read from USD.

Focused test:

```sh
PYTHONPATH=/tmp/rig217-usd:/workspace/cook230/tools/characters /workspace/cityenv/bin/python -m unittest tools/characters/test_cook_stock_tracks.py
```
