# Painted race surfaces

The four original ImageGen road tiles cover Neon Meridian, Ember Skyway, Cryo Loop and Acid Spire in that order. Career and generated tracks select the same tile as their lighting theme. The art was created from text alone. No reference game pixels are included.

The 256 × 256 RGB files are material inputs. Positive V follows the course. The road repeats once per section, with the outer eight rows blended into the opposite edge. The starting checks, boost pad and lane paint use the same underlying tile. The gameplay surface and collision profile stay unchanged.

The four 256 × 64 rows of `trim.png` run from top to bottom. They hold the kerb, steel braces, hazard stripes and corner blocks. The kerb uses two source samples per longitudinal texel for its 64 × 128 material. It repeats about every four metres. The three wall patterns use 64 × 256 materials. Route lettering uses the brace row under a 64 × 512 label. The bake adds the theme's edge lights. Only the active asphalt and the shared trim are decoded during mesh construction.

## Source and packing

Keep the original PNGs in the private CorePunch working-materials library under Arcline track surfaces. Verify each master against its SHA-256 below and run `sips --resampleHeightWidth 256 256 "$master" --out "$runtime"`. Only the game tiles ship.

| File | Master SHA-256 |
| --- | --- |
| asphalt.png | `e29079a7fcc2e426736dee1f25fddb7223687f681e7c826924ef4031a68f3f40` |
| trim.png | `e8cf18f192a32e209810539ea224e44ab66571bd0a8a092208318d1d7aac2668` |
| ember.png | `7df265671e2c2461b4e54d6fb241df4320dbec7f526f8cfc91f75f07e387c375` |
| cryo.png | `559d881c64c12eb9da2ffae1c22db7412770881c84f00b4d1c03fd26712d2c03` |
| acid.png | `0a0599602dfe22a4fc317dcc97f966835f6651ae9704b17186c3fe618e2908b8` |
