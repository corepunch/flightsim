# Harbor District asset replacements

- Fit [façade photographs](../FACADE_WORKFLOW.md) to surveyed openings at every LOD. Give multi-storey fronts a distinct ground floor and taller buildings a suitable second storey. Reserve plain tiles for roofs, blind walls, returns and trim. Keep storefront bays 256 texels high and 256 or 512 wide.
- Use documented CC0 photographs for environment surfaces. Start with 256 × 256 ground tiles and 64 × 256 paths. Check UVs through bends, repeat along paths and clamp across them. Keep size checks current.
- Use the [San Andreas reference](../../../plugins/city/tools/props/SAN_ANDREAS_PROPS.md) for object density, variety and polygon budgets. Create original art and layouts. Keep reference game files out of the project.
- Follow the [Scener guide](../../../plugins/city/tools/props/STREET_PROPS.md#start-a-new-model) for props and furniture. Use reusable prefabs, cheaper distant models, shared tiles at 160 texels per metre, compact printed details and vertex AO. Check placement and collision. Limit procedural finishes to this kit.
- Bake each LOD with the full assembly and opaque floor. Check contact shadows under beams and canopies. Keep geometry shadows for cars and characters. No blob shadows.
- Follow the [Tripo P2 workflow](../CHARACTERS.md#tripo-p2-workflow) for character concepts, geometry and the local texture bake. Use the [character checklist](../CHARACTERS.md#modeling-checklist) for skinning and script-based cooking. No Blender.
