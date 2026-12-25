# Harbor civic landmarks

These are three **original** Port Fortune designs, not exact reproductions of the
reference buildings or commercial branding. Their dimensional source lives in
`maps/Smena.json: landmarks`. The normal City generator, collision, skyline
lighting, window hits, material palette and mesh plugin remain the authorities.

| Landmark | Physical location | Original architectural design |
|---|---|---|
| Fortune Crown | Existing Financial District office lot, base 56.26 m | Four nested physically supported setbacks, vertical stone piers and a narrow lantern/crown; 119.81 m crest. |
| Grand Meridian | Existing Hotel Row hotel, -83..-26 m / 72..110 m | Original eight-storey hotel, retained actual garage and entrance, masonry pilasters, layered cornices, central slate/zinc mansard and four hipped corner pavilions; 38.5 m crest. |
| St. Elian | Vacant east edge of the central park, x=344..369, z=59..118 | Original Gothic cruciform building with polygonal apse, two belfries and true steep roof meshes, clerestory, pointed recessed fixed glazing and central rose. 47.12 m crest. The new 342 m² paved forecourt connects to the existing public park promenade; main closed entrance at (356.5,59). |

## Shared construction rules

* Existing lot selectors fail closed if the exact surveyed bounds/use change.
  The physical base lot and its prior traffic/resident identities are retained.
  Every new upper part belongs to a named flat supporting roof; unsupported,
  unsupported-overlap and duplicate footprints are rejected. The ordinary
  `BuildingCompiler` emits the VBP6 facade and BLD2 collision volume through the
  same elevation calculation and skyline receiver. No separate scene overlay.
* The civic body is reserved before landscaping/footing/traffic. The original
  park pathways are untouched; the forecourt is the same walk/terrain paving
  geometry, not an image or false sidewalk. This public site creates no fictitious
  private address/trip. Its physical walls and actual approach are nevertheless
  included in clearance and paving. The curb demand model distinguishes a
  public walk-only destination from original occupied residential/commercial
  frontage, retaining the physical solids for fitting.
* Art Deco and grand hotel photo bays use **existing** VBP6 run bounds to leave
  explicitly window-free stone corner margins; renderer fills those margins.
  No extra UV or packet format. The existing photo opening fit and damage
  geometry are not overdrawn. Gothic is a separate fixed masonry/glazing profile,
  with actual recessed apertures, two circular arch arcs meeting at the Apex,
  rose tracery, and a standard surveyed closed main entrance. No generic office
  stair core or generic HVAC is scattered into the explicitly composed roof.
* `check-landmarks.py` validates physical packets. With `--baseline`, it additionally
  asserts all previous BLD2 collision records, every fitted/ordinary parking
  identity, travel lanes, signals, scheduled buses and navigation remain intact.
  `HCheckBuildings` checks the actual new 17 plans at close/flat/skyline detail.
  `LandmarkStreetReview` runs the real HWorld and HRenderer on paired identical
  street-height views; candidate also walks the actual forecourt to its closed door.

## Grand Meridian interior and porte-cochère (next, not implemented)

Do **not** make the outside hotel permanently load an interior, or advertise a
fake entrance. The next scoped addition should use a verified existing pedestrian
entrance separate from the south garage, with a physically fitting canopy/column
clearance shared by the exterior structure compiler. Survey street/sidewalk/garage
and real door first. The accessible slice should be a compressed weather vestibule
under the canopy, double-height reception, side circulation gallery, then a lounge
or stair. Harbor currently has car/action transitions and photo-backed window interiors,
not an enterable BSP-local-world portal. Add a scoped session mode transaction
using the existing shared Q3 BSP `WorldLoaderV1` used by Driftline; reuse the
City terrain-ring ownership for the exterior rather than retaining both render
worlds. Use baked lightmaps/vertex shading and normalized spawn/exit transforms. The interior needs a closed physical shell and real door trigger with
round-trip entry/exit, no duplicate street collision, no active interior render or
resource ownership until admitted. Native walking from the sidewalk, entering,
exiting in the same exterior pose, preserved garage operation, and post-exit
memory/weak-owner release are acceptance requirements. Until such tests pass,
Grand Meridian and St. Elian remain authentic closed exterior architecture.

## Design references (primary architectural records)

* [Empire State Building, architecture and design](https://www.esbnyc.com/about/architecture-design): setbacks, vertical composition and Art Deco stone/metal language.
* [U.S. National Register, St. Patrick's Cathedral](https://npgallery.nps.gov/NRHP/GetAsset/NRHP/76001250_text) and [NYC LPC cathedral presentation](https://www.nyc.gov/assets/lpc/downloads/pdf/presentation-materials/20180313/St.%20Patrick%27s%20transfer%20air%20rights..pdf): Gothic portal, tracery and twin slender spire silhouette.
* [NYC LPC Plaza Hotel exterior designation](https://s-media.nyc.gov/agencies/lpc/lp/0265.pdf), [768 Fifth Avenue architectural presentation](https://www.nyc.gov/assets/lpc/downloads/pdf/presentation-materials/20230131/768-Fifth-Avenue.pdf) and [Plaza interior landmark report](https://s-media.nyc.gov/agencies/lpc/lp/2174.pdf): street-level stone, formal mansard, connected public rooms and layered threshold/reception sequence.
