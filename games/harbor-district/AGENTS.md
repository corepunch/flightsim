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

## Full-city review memory

The scheduled-passenger and industrial-gate observation runners default to
one concurrent native city. On a larger review host, set
`HARBOR_REVIEW_JOBS` to opt in to parallelism; the worker count is still capped
at one per 8 GiB of installed RAM and by each runner's original fan-out.
The scheduled-ride, ordinary-transit, fitted-parking and industrial-work
review executables share a per-user process permit before creating a world,
so independent launchers also respect the same hardware ceiling. Permits are
released on process exit, including failure or interruption.

Use the simulation-only `HSession` initializer for an observation that ticks
`HWorld` directly. It shares the interactive production startup (quests,
service, traffic and scheduled passengers) without allocating an unused chart,
HUD and city presentation. Keep display-path tests on the interactive session;
physical stage evidence still instantiates the native renderer with the real
world at that stage. Give long numerical loops a bounded autorelease pool and
release any cold checkpoint verification world before resuming the live trip.

## On-demand guides

Read only the guide relevant to the change.

- [Street layout, crossings and district generation](guides/streets.md)
- [Façades, textures, props, lighting and characters](guides/assets.md)

## First-frame memory probe

On macOS, run `games/harbor-district/tests/check-first-frame-memory.sh` from the
repository root. An optional log directory follows the command. The probe
checks pixel coverage in separate runs before recording the memory samples.

Each `RAMP` row contains run ID, target dimensions, phase, physical footprint,
live malloc bytes, live malloc blocks, allocated malloc bytes, Metal device
allocation bytes, and resident bytes, in that order. These counters can
overlap. The released phase retains the device to read its allocation counter.
