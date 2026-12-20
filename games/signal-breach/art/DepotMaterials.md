# Signal Breach environment materials

These are original painted and procedural diffuse swatches for the service canal and rail foundry.
No artwork, mesh, or disc content from Cannon Spike forms part of these swatches.
They are designed for the closer angled overhead camera: read first as different
surfaces, then show weathering as the player comes closer.

The drawn deck, foundry, oxide and canal albedo tiles live in `art/materials/`. They are original ImageGen artwork adapted to four-metre repeats: no film images, labels or baked lamp pools. Packaging and the depot bake copy these PNGs unchanged; the cache key includes their content. The other textures are generated with Pillow. To generate
them separately, run the following command at the repository root.

```sh
python3 games/signal-breach/art/generate_textures.py
```

The generated files are cached under `build/TextureCache/SignalBreach/textures/`.
In both the app and the Radiant export, the path below `textures/` identifies a
reusable texture set. Painted masters and emission masks use lossless PNG. Procedural RGB tiles may use JPEG when smaller. The depot uses **64 diffuse texels per metre**.
A 256 × 256 tile repeats every four metres on both axes. Planar projection measures distances on
each face, and drum walls unwrap along their perimeter.

| Map | World width per repeat | Intended use |
| --- | ---: | --- |
| `masonry/paving` | 4 m | Weathered limestone deck, individual aggregate slabs |
| `masonry/canal` | 4 m | Olive damp concrete, mineral flecks and dark runnels |
| `masonry/basalt` | 4 m | Cool retaining walls, broken staggered stone courses |
| `masonry/brick` | 4 m | Smoke-dark brickwork, grain and recessed mortar |
| `industrial/grate` | 4 m | Dark keyed access covers and trench bridges |
| `industrial/hazard` | 4 m | Small ochre-striped lips and service markings |
| `industrial/oxide` | 4 m | Painted patinated service bulkheads, seams and fasteners |
| `industrial/foundry` | 4 m | Painted rail bay deck, grooves, bolt heads and soot |
| `industrial/deck` | 4 m | Painted blue-gray bridge steel, removable plates and worn fasteners |
| `industrial/zinc` | 4 m | Weathered galvanized caps, rails and reactor collars |
| `industrial/ochre` | 4 m | Faded safety paint on trusses, crane beams and wayfinding |
| `industrial/skirting` | 4 m | Dark kick plates at the bases of walls and gate flanks |
| `industrial/ceramic` | 4 m | Heat-stained reactor cladding with brown edge bands |
| `liquids/coolant` | 4 m | Dark teal water with lateral ripples |

Grates and panel joins bake a little relief to keep the fine details visible at
iPhone scale; use the actual lights for larger shadows. Restrict hazard striping
to accents so the environment does not compete with characters or effects.

The secondary UV channel measures distance along and away from exposed rims.
The 256 × 16 `industrial/edge-wear.png` strip covers 4 × 0.25 metres. Its red and green
channels drive exposed substrate and tarnish in the surface shader. The
centreline lies on the physical edge and the ends across the width are clean.
Zinc rail caps use a 32-metre strip at the same density. Long, faint rubs overlap
clusters of deeper chips, with independent widths and pigment opacity. The top
and side of each straight rim meet at the same point in the pattern.
Water, luminous strips, and slab interiors use their base materials.

Work-lamp lenses and status panels in `lights/` use paired diffuse and RGB emission
textures. The `lamp-cyan`, `lamp-amber`, `panel-cyan`, and `panel-amber`
families each have a 64 × 64 diffuse tile and a matching `-emit.png`.
Black pixels leave the metal bezel and screws dependent on the lightmap.
The colored pixels make the lens strips, display markings, and LEDs
self-lit using the same UVs as the diffuse tile. The 128 × 32 `strip-cyan`
and `strip-amber` bulkhead lenses also use emission masks. The bake reads
their masks as the colour source for area lights, so nearby floors and
walls pick up the hue of the lens.

`industrial/service-panels.png` is a 512 × 512 original ImageGen atlas. Its
2 × 2 cells, read across each row from the top, are a grille, copper
manifold, latched hatch and heavy grid. These are inset cartridges, not
repeating wall tiles. The scene makes the frames, narrow exhaust louvers,
couplers and exposed pipe bends in geometry so they have depth from the
overhead camera. Keep the artwork inside each cell and sample within
its border.
