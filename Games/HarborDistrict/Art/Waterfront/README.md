# Waterfront business signs

The built-in ImageGen tool generated the sign sheet for Harbor District.
It supplies lettering and emblems only. Walls, awnings, frames and road
surfaces retain their photographic materials. Sign IDs in district.json
select a strip of this sheet. Each strip is cropped before mipmapping.

Encode the shipping atlas from the full-size master in this directory.

```sh
sips -s format jpeg -s formatOptions 92 signs.png --out ../../Data/Waterfront/signs.jpg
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
