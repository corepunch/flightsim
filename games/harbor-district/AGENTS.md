# Harbor District iteration

Follow the [project workflow](../../AGENTS.md#match-the-work-to-the-request).
For example, changing the camera's near clipping distance changes only
`zNear` in `Swift/HarborRenderer.swift`. Check the value and diff, commit and
stop. Leave lighting, fog, map data and the built app alone. Neither
headless suite renders the camera view.

- **No builds or visual reviews without an explicit request for each.**
  This includes app packages, Swift test compilation, review tools, map
  generation, simulator runs and captures, even when a linked guide lists them.
- **Routine asset changes have a 60-second budget through commit.** Search
  relevant references, update the affected assets and metadata, then run
  `games/harbor-district/Tests/check.sh assets` once for façades, storefronts,
  signs and interiors. For other art use its focused file validator. Check
  the scoped diff and whitespace, commit and stop. No map preparation,
  network access, simulation, Metal, or app build lock on this path.
- For building geometry, storefront UVs and LOD logic use the `geometry`
  group. It needs no Metal device or traffic simulation. Swift groups can
  compile tests. Without a build request use a current test binary directly
  or a source check and disclose any untested behavior.
- For simulation or district changes run `games/harbor-district/Tests/check.sh`
  with the relevant group from the repository root. Choose `playthrough` for
  missions, `simulation` for actors and vehicles, `district` for the map,
  `buildings` for surfaces and interiors, or `survey` for district preparation.
  The three Swift groups for simulation, district and buildings each run
  part of the traffic checks. Run without arguments for changes to traffic
  or shared world state so every group runs.
- For renderer logic, use the smallest check that exercises it. For an
  explicitly requested visual comparison use an existing review and the
  requested view. Reuse valid outputs.

# Harbor District streets

Edit [Smena.json](Maps/Smena.json) in local metres. Keep terrain, collision
and the [street plan](STREETS.md) in agreement. For a generator fix, use a
small plan in `../../plugins/city/tests/check-survey-square.py` or `../../plugins/city/tests/check-road-markings.py`.
Check the affected span and a nearby boundary such as a driveway. Keep
sidewalks continuous to the curb and preserve lowered crossings. The
`survey` group checks preparation and images separately from these examples.

Generate the full district only on explicit request. Run the local examples
first, then generate once in the normal output directory and reuse it for
measurements and any requested review. If the full district reveals a gap,
capture it in a small example before generating again.

# Harbor District asset replacements

- **Always use photographed building façade textures on building elevations.**
  Fit a photograph of a building front, storey strip, window bay or storefront
  to the surveyed openings and actual wall proportions. Use its architectural
  detail on the visible façade at every LOD. Plain material tiles are for
  roofs, blind party walls, returns and narrow trim. Give every multi-storey
  street frontage a distinct ground storey and give suitable taller buildings
  a distinct second storey as part of the base. Follow the
  [façade workflow](FACADE_WORKFLOW.md).
- **Use GTA: San Andreas as Harbor District's content reference.** Match the *types* of objects that give each location its purpose, the *amount* of detail and repetition per block or room, the *quality* visible from the gameplay camera, and the *structure* of the sets, reusable parts and shared materials. Start with the [district and model catalogue](../../plugins/city/tools/props/SAN_ANDREAS_PROPS.md). Compare similar spaces and count variants separately from placements. Build original Harbor art and layouts. Keep reference game files out of the project.
- **Follow the [Scener modeling guide](../../plugins/city/tools/props/STREET_PROPS.md#start-a-new-model) for street props and furniture.** Author reusable Scener prefabs and their cheaper distant versions. Use shared full-colour tiles at 160 texels per metre, compact print sheets with real fonts, and grayscale vertex colour for AO. The procedural finish exception covers this kit only. Check mesh data, placement and collision. Check packaged resources on requested builds.
- **Keep polygon counts at PS2-era levels.** Use comparable objects in *GTA: San Andreas* as the reference for new and revised models. Spend triangles on silhouettes, visible openings, articulation and essential vertex AO. Keep repeated parts such as boards square-edged by default. Use smooth normals and textures for fine detail. Check final triangle counts for each LOD at gameplay distance and account for how many copies appear together. Follow the [prop budget guide](../../plugins/city/tools/props/STREET_PROPS.md#ps2-era-triangle-budgets) for street and interior furnishings.
- For character work, follow the [modeling checklist](CHARACTERS.md#modeling-checklist) for mirrored geometry, seam direction, collar depth and face fitting. In-game review requires an explicit request.
- Replacing art means replacing it **everywhere** in this project. Search references in districts, LODs, defaults, preview code, sample scenes, asset cookers and packaging rules. Do not retain obsolete art as a hidden fallback.
- Remove superseded assets, duplicate geometry builders, materials, imports, and stale references in the same change. Before deleting files, verify references in game data, build rules, tools, test fixtures and other projects. Retain active source inputs and shared assets used elsewhere. Never remove another game's files as cleanup.
- For logic fixes check the reported case and a second case using fixtures. Add a focused regression check for the shared rule. Reserve near and far visual checks for an explicit review request.
- **Budget surface textures by use.** Start with 256 × 256 or smaller for tiled ground and 64 × 256 for narrow paths. Check the UV scale through bends, clamp across the strip and repeat along it. Verify the mip level used for any fixed-scale detail after resizing. Document the visible need for larger tiles and keep image size checks in sync with shipped assets.
- **Keep one-storey storefronts 256 texels high.** Use 256 × 256 for roughly square bays and 512 × 256 (width × height) for wide bays. Preserve the photographed proportions in the model. These dimensions apply per bay inside a shared sheet too.
- **Always include the floor in ambient occlusion.** Bake each distance model against its complete assembly and an opaque floor, even when the floor is supplied by the map. Sample tall columns at the foot, in the middle and at the head. Check that the joints under beams and canopies are darker than the exposed middle.
- Keep environment surfaces photo-based and CC0, with documented provenance. No generated environment diffuse textures. For faces, [paint directly on the head UV layout](Art/CharacterPortraits/README.md); never project or blend headshots. For a requested visual review check front, profiles and rear seams in the game renderer. Garment islands may use registered front/back views. Cook with scripts; do not use Blender.

- Cars and characters must not use painted or projected blob shadows. Keep normal geometry-based shadow casting and static environment AO.
