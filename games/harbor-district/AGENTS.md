# Harbor District iteration

Follow the [project workflow](../../AGENTS.md#match-the-work-to-the-request).
Run `games/harbor-district/tests/check.sh` from the repository root with the
applicable groups in one invocation. Reuse compiled checks and preview tools.

| Change | Group |
| --- | --- |
| Façades, storefronts, signs or interiors artwork | `assets` |
| Building geometry, UVs or LODs | `geometry` |
| Building surfaces and interiors logic | `buildings` includes `geometry` |
| Missions, actors and vehicles, map or district preparation | `playthrough`, `simulation`, `district` or `survey` respectively |
| Traffic or shared world state | All groups, omit arguments |

For other art use its focused validator. For renderer changes choose the smallest
check exercising the behavior. Use the [existing reviews](tests/build-review.sh)
for requested views. Build their tools as needed.

## On-demand guides

Read only the guide relevant to the change.

- [Street layout, crossings and district generation](guides/streets.md)
- [Façades, textures, props, lighting and characters](guides/assets.md)
