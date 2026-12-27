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

## Harbor District on macOS

The resource phase runs `bundle_harbor_tracks` after copying stock USDZ files.
It uses Python 3.12 and OpenUSD 26.11 via uv. Staged tracks live in
`data/people/stock-tracks` inside the bundle. The source copy excludes
that generated directory so stale tracks cannot enter a fresh or incremental
build. Set `HARBOR_COOK_STOCK_TRACKS=0` to skip cooking.

During playback the whole set for each appearance must pass the source
digest, clip and joint checks. Missing or invalid sets use the authored
animations. An absolute `HARBOR_STOCK_TRACKS_DIR` selects a test directory.
An empty value forces authored playback for a matched comparison. A complete
set shares the immutable slot table across actors. Blend times, pose samples
and bone transforms belong to the individual player.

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
