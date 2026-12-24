# Driftline credits

## Industrial surfaces

Driftline and Signal Breach share one shipping palette in
[resources/industrial-surfaces](../../resources/industrial-surfaces). The
released images are derived from ambientCG DiamondPlate008A and MetalPlates001
(Lennart Demes), and Poly Haven Metal Plate 02 (Rob Tuytel) and Concrete Wall 006
(Charlotte Baglioni / Dario Barresi). All four sources are CC0. Panel designs,
perforated alpha masks, deck layouts, station signs and emission masks are
original to FlightSim. Exact source URLs, licenses, and source/output SHA-256
digests are recorded in the shared provenance.json. No WIP reference pack or
derivative is required to build, test or ship these stations.

## Other art

Station and ship interiors are original Quake III brush maps built by
[`build_interiors.py`](art/build_interiors.py). Terminals, crates, helms and
other fittings are separate original prop meshes. The hangar bay mesh is
original, built by [`build_hangar.py`](art/build_hangar.py).
On-foot player, hangar crew and NPC bodies use the project's authored Harbor
body geometry and UVs, rebuilt original flightdeck suit and footwear textures,
an independent 22-joint garment rig, and six licensed project locomotion clips.
The private runtime pack is staged explicitly; raw third-party animations,
legacy character rigs and old stripe-painted garments are not shipped. See
[crew source and integration](art/crew/INTEGRATION.md) and [provenance](art/crew/SOURCES.md).
Ships, stations, asteroids and traffic hulls come from the Kestrel Frontier
base pack. Footstep, airlock, trade, contract, shipyard, dock, scan, heat and
jettison cues are original synthesized clips from [`build_audio.py`](art/build_audio.py).
Flight engine and boost loops reuse the shared `resources/audio` files.

Local working profile: see `art/STATION_GEOMETRY.md` for Andromeda noncommercial/private authoring; a normal clone, CI, or App Store build uses the independent CC0 kit. Do not commit any private originals, baked derivatives or private captures.
