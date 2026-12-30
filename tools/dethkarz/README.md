# Dethkarz disc workflow

Read a local PC disc image directly for Arcline reference work. The tool seeks into the DKZ archive inside the ISO. It never mounts the image, launches the installer, or needs a previously extracted library. The ISO and exports stay out of the game build and Git.

Use Python 3.9 or newer. Install Pillow for PNG and GLB export. Only the two installer loading screens need `unshield` (on macOS, `brew install unshield`). The tool extracts those two BMPs from a temporary copy of the installer cabinet and releases it on exit.

## Find and select assets

Run from the repository root. The tool uses the only `/Volumes/*/Dethkarz.iso` it finds. Pass `--iso PATH` to select another file. Without an output option these commands only list names.

```sh
python3 tools/dethkarz textures '*road*'
python3 tools/dethkarz cars
python3 tools/dethkarz tracks
python3 tools/dethkarz --iso /Volumes/GAMES_128/Dethkarz.iso tracks 'TheKeys*'
```

Names and quoted glob patterns are case-insensitive. Use a texture's full listed path to distinguish files from different courses. A single match can go directly to a consumer through a pipe. Diagnostics go to standard error.

```sh
python3 tools/dethkarz textures Data/Models/Tracks/TheCity/wall1.bmp --stdout | file -
python3 tools/dethkarz cars Fast_Iridium --stdout | file -
```

## Export on demand

Use `--out` for a new or empty directory. Each selection is independent. A model export decodes only referenced images and embeds them in its GLB. Keep private outputs in ignored `build/` or outside the checkout.

```sh
python3 tools/dethkarz textures 'Data/Models/Tracks/TheCity/*' --out build/dethkarz/city-art
python3 tools/dethkarz tracks TheCity_Platinum --out build/dethkarz/city
python3 tools/dethkarz cars 'Fast*' --out build/dethkarz/fast
```

To recreate the full searchable library, run `python3 tools/dethkarz all --out build/dethkarz/library` and open its `index.html`. Add `--originals` to that command only if the raw files and their SHA-256 ledger are needed. All these exports can be regenerated from the ISO.

## What the exports contain

- Images retain the source extension before `.png` so BMP and TGA variants can coexist. The full disc has 922 images including mipmaps, interface graphics, the PSD composite and installer loading screens. The texture CSV records dimensions, source hashes and alpha usage.
- The 12 static track GLBs follow the active object lists. The 13 cars include LOD0 bodies and four wheel nodes positioned from each vehicle's settings. The exporter maps source XYZ to (x, z, −y), preserves UVs, groups by material and omits zero-area triangles. Sky domes, collision, physics and original lighting effects remain separate from the GLBs.
- The GLBs approximate transparency, two-sided surfaces and green color keys. PNGs preserve the original pixels. Materials resolve by stem within the layout, family and shared texture folders, preferring alpha and then TGA for ties. Two materials on the verified disc use diffuse color alone because their images are missing from those folders. They are UnderwaterRocks on TheKeys Iridium and noIcon on TheKeys Titanium. See `materials.csv` for each binding.
- Each track also exports a starting grid and both raw rails as CSV. Rails store 12 little-endian floats per sample. Columns after XYZ retain generic names because their meaning is unverified. Coordinates remain in source space. Rail 1 has jumps on all TheMoon layouts and ThePole Titanium, reaching about 20,000 units on TheMoon Iridium. Review these before using them as continuous racing lines.

## Checks

Run `python3 -m unittest discover -s tools/dethkarz` for the headless synthetic tests. The verified PC ISO has SHA-256 `a8084f01e457dab03ee415558d8659b32bcf0b5e9f6273cdbdea7eb63f4ad7f3`. Its complete export has 185,208 track triangles and 8,363 car triangles.
