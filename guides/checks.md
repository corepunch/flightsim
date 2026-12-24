# Checks and builds

- **Game code** — Run the affected game's checks. See [Harbor District](../games/harbor-district/AGENTS.md) for its groups.
- **Shared engine or flight logic** — Run `./tools/run-unit-checks.sh` once. Keep it headless, offline and within five seconds. Run both suites only for changes crossing both boundaries.
- **Build or install** — Use the selected game's [Make target](../ARCHITECTURE.md#compile-or-package) for the requested destination. A device install needs no simulator build. Default to `make ios-simulator` for platform changes. See [publishing](../PUBLISHING.md) for releases.
