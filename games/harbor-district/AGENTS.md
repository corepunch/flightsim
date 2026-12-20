# Harbor District iteration

Follow the [project workflow](../../AGENTS.md#match-the-work-to-the-request).
Run `games/harbor-district/Tests/check.sh` from the repository root with the
applicable groups in one invocation. Reuse compiled checks and preview tools.

| Change | Group |
| --- | --- |
| Façades, storefronts, signs or interiors artwork | `assets` |
| Building geometry, UVs or LODs | `geometry` |
| Building surfaces and interiors logic | `buildings` includes `geometry` |
| Missions, actors and vehicles, map or district preparation | `playthrough`, `simulation`, `district` or `survey` respectively |
| Traffic or shared world state | All groups, omit arguments |

For other art use its focused validator. For renderer changes choose the smallest
check exercising the behavior. Use the [existing reviews](Tests/build-review.sh)
for requested views. Build their tools as needed.

# Harbor District streets

Edit [Smena.json](Maps/Smena.json) in local metres. Align terrain, collision
and the [street plan](STREETS.md). Preserve curb continuity and lowered crossings.
Test the affected span and a nearby boundary using the small survey square or
road marking examples in `plugins/city/tests/`. Generate the full district only
on explicit request and reuse the output.

# Harbor District asset replacements

- Fit [façade photographs](FACADE_WORKFLOW.md) to surveyed openings at every LOD. Give multi-storey fronts a distinct ground floor and taller buildings a suitable second storey. Reserve plain tiles for roofs, blind walls, returns and trim. Keep storefront bays 256 texels high and 256 or 512 wide.
- Use documented CC0 photographs for environment surfaces. Start with 256 × 256 ground tiles and 64 × 256 paths. Check UVs through bends, repeat along paths and clamp across them. Keep size checks current.
- Use the [San Andreas reference](../../plugins/city/tools/props/SAN_ANDREAS_PROPS.md) for object density, variety and polygon budgets. Create original art and layouts. Keep reference game files out of the project.
- Follow the [Scener guide](../../plugins/city/tools/props/STREET_PROPS.md#start-a-new-model) for props and furniture. Use reusable prefabs, cheaper distant models, shared tiles at 160 texels per metre, compact printed details and vertex AO. Check placement and collision. Limit procedural finishes to this kit.
- Bake each LOD with the full assembly and opaque floor. Check contact shadows under beams and canopies. Keep geometry shadows for cars and characters. No blob shadows.
- Follow the [character checklist](CHARACTERS.md#modeling-checklist). [Paint faces on the UV layout](Art/CharacterPortraits/README.md). Use registered garment views and script-based cooking. No Blender.
