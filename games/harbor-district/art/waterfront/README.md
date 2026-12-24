# Waterfront business signs

The built-in ImageGen tool generated the sign sheet for Harbor District.
This is a stand-alone art study. The runtime street survey uses no
placement data or graphics from this sheet.

The unused master and its JPEG derivative are now local-only and Git ignored;
keep them with authoring backups rather than runtime assets. Their original
SHA-256 identities are recorded below for provenance. Neither is required to
build or cook Harbor. The prompt and encoding recipe remain tracked.

| Local-only file | Original bytes | SHA-256 |
| --- | ---: | --- |
| `signs.png` | 3,038,345 | `084000959c67e59cfa84b159772c27b32a234ff3268c50546c511d5d36782cf1` |
| `signs.jpg` | 887,693 | `f215618630a476c7b342b2edf2702c5b8abb2e748577396dcdf520be2fe4ff7b` |

Encode the reference atlas beside its full-size master.

```sh
sips -s format jpeg -s formatOptions 92 signs.png --out signs.jpg
```

## Generation prompt

One square production texture atlas for an original coastal city game. Exactly SIX edge-to-edge horizontal bands stacked vertically. One single column. All six stripes exactly equal height, each is a long 6:1 rectangular storefront fascia graphic running full width, completely flat straight-on print-ready artwork, with NO space, NO gutters between rows. Precise large bespoke signwriter lettering easily read from a distance, centered vertically in each band with 13% safe padding on all sides. Beautiful, authentic sunbelt waterfront shops, sophisticated late 1990s American painted signage. Vary typography and icon placement. Subtle painted enamel patina, crisp bold contrast. No buildings, no frames around sheet, no perspective, no shadows or lighting, no extrusions, NO other words, no numbers. Text must be EXACT.
Top band, midnight navy: elegant gold sea fan shell emblem beside "HOTEL MARIS" in large ivory art deco capitals, fine gold rules.
Second band, dark vermilion red: a charming cream line illustration of a lobster beside "RED CLAW" in bold cream retro slab lettering, then smaller "SEAFOOD" on same line, vintage roadhouse.
Third band, warm ivory: geometric turquoise roof and wave icon, "TIDEWAY REALTY" in bold deep teal sans serif capitals.
Fourth band, deep jade green: ivory palm tree silhouette on the right, "PALM COURT HOTEL" in chic white vintage resort lettering with soft golden accents.
Fifth band, butter yellow: dark terracotta bold Italian hand-lettered script "Luna Pizza" and a small painted tomato with leaves, red check accents only on left and right ends.
Bottom band, deep cobalt blue: stylized white sailboat emblem and "BAY REAL ESTATE" in large bold white condensed sans serif.
Keep all six logos different and spelled perfectly, strictly one complete horizontal logo per band, no extra captions.
