# Stock animation SKL1 cooker

Install the pinned USD Python package alongside the character tool dependencies in a Python 3.12 environment.

```sh
python3 -m pip install usd-core==26.11
python3 tools/characters/cook_stock_tracks.py source.usdz output.skl
```

The batch form scans a directory of USDZ files, skips archives without an animation, and writes one `<stem>.skl` per motion. Every motion must have exactly one skeleton and one animation. Use an empty output directory for a fresh batch. The cooker replaces each destination atomically after validation and leaves skipped files untouched.

```sh
python3 tools/characters/cook_stock_tracks.py games/harbor-district/data/people /tmp/cooked-stock --batch
```

The cooker accepts self-contained USDZ sources with one ordered joint hierarchy and one frame per timecode starting at zero. It rejects parent gaps, non-unit authored scales, blend shapes, unsupported channel layouts, non-finite values, invalid quaternions, and unsupported rates or dimensions. The SKL1 output embeds the SHA256 of the exact source archive. Its decoder checks the complete layout and the cook compares every decoded float32 sample bit-for-bit with the samples it read from USD.

Run the focused tests from the repository root.

```sh
python3 -m unittest discover -s tools/characters -p test_cook_stock_tracks.py
```

## Layout

Each little-endian file starts with the four bytes `SKL1`, seven unsigned
32-bit words and the 32-byte SHA256 digest of the source archive. The words
hold file size, joint count, frame count, frames per second, name offset,
sample offset and a reserved zero. Offsets count bytes from the file start.

Each joint has four unsigned 32-bit words in source order. They locate the
NUL-terminated ASCII path, identify its immediate parent by index (all ones
for a root), and locate translation and rotation. The high bit of either
track offset marks a single constant sample. Other tracks contain one sample
per frame. Paths have zero padding to the next four-byte boundary. Joint
samples follow without gaps, XYZ then XYZW, in float32. The last sample
occurs at `(frameCount - 1) / fps` seconds.
