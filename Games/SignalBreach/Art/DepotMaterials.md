# Signal Breach environment materials

These are original procedural diffuse swatches for the service canal and rail foundry.
No artwork, mesh, or disc content from Cannon Spike forms part of these swatches.
They are designed for the closer angled overhead camera: read first as different
surfaces, then show weathering as the player comes closer.

Regenerate from the game checkout with Pillow installed:

```sh
python3 Games/SignalBreach/Art/generate_depot_textures.py
```

The 256 × 256 RGB surface tiles live in `Environment/DepotTextures`. The output is
deterministic with no external image sources. The depot uses **64 diffuse texels per metre**. A tile repeats every four metres on both axes. Planar projection uses distances measured on each face, drum walls unwrap along the perimeter, and the lettering on floor signs uses the same density.

| Map | World width per repeat | Intended use |
| --- | ---: | --- |
| `paving.png` | 4 m | Weathered limestone deck, individual aggregate slabs |
| `canal.png` | 4 m | Olive damp concrete, mineral flecks and dark runnels |
| `basalt.png` | 4 m | Cool retaining walls, broken staggered stone courses |
| `grate.png` | 4 m | Dark keyed access covers and trench bridges |
| `hazard.png` | 4 m | Small ochre-striped lips and service markings |
| `oxide.png` | 4 m | Cool blue patinated steel panels, rust and fixings |
| `foundry.png` | 4 m | Warm rail bay deck, grooves, bolt heads and soot |
| `brick.png` | 4 m | Smoke-dark brickwork, grain and recessed mortar |
| `coolant.png` | 4 m | Dark teal water with non-photographic lateral ripples |
| `deck.png` | 4 m | Blue-gray bridge tread plates, alternating seams and fixings |
| `zinc.png` | 4 m | Weathered galvanized caps, rails and reactor collars |
| `ochre.png` | 4 m | Faded safety paint on trusses, crane beams and wayfinding |
| `ceramic.png` | 4 m | Heat-stained reactor cladding with brown edge bands |

Grates and panel joins bake a little relief to keep the fine details visible at
iPhone scale; use the actual lights for larger shadows. Restrict hazard striping
to accents so the environment does not compete with characters or effects.

The secondary UV channel measures distance along and away from exposed rims.
The 256 × 16 `edge-wear.png` strip covers 4 × 0.25 metres. Its red and green
channels drive exposed substrate and tarnish in the surface shader. The
centreline lies on the physical edge and the ends across the width are clean.
Zinc rail caps use a 32-metre strip at the same density. Long, faint rubs overlap
clusters of deeper chips, with independent widths and pigment opacity. The top
and side of each straight rim meet at the same point in the pattern.
Water, luminous strips, and slab interiors use their base materials.

Work-lamp lenses and status panels use paired diffuse and RGB emission
textures. The `lamp-cyan`, `lamp-amber`, `panel-cyan`, and `panel-amber`
families each have a 64 × 64 diffuse tile and a matching `-emit.png`.
Black pixels leave the metal bezel and screws dependent on the lightmap.
The colored pixels make the lens strips, display markings, and LEDs
self-lit using the same UVs as the diffuse tile. The work lamps' scene
lights supply the illumination and shadows around their housings.
