# Driftline

Open-world station sandbox. Start on foot in the hangar, board any of six
parked ships, fly the sector, trade at station markets, then land and swap
hulls.

The public source compile does not download licensed files:

```sh
make all GAME=driftline
```

A playable app requires the separately supplied owner-authorized crew runtime
pack. Keep it outside the repository; see
[crew installation and provenance](art/crew/INTEGRATION.md).

```sh
export FLIGHT_CREW_PACK=flightdeck-v3
export FLIGHT_PRIVATE_ASSET_CACHE="$HOME/Library/Caches/CorePunch/FlightSimPrivate"
python3 tools/art/stage_driftline_crew.py --check
make run-driftline
```

The default pack-less source build is not a playable placeholder crew demo.
A packaging attempt without the correct cache fails before app replacement.

On-foot: WASD, mouse look, Return to board, T for the market.
Flight: mouse pitch and yaw, A/D roll, W/S throttle, T cycles nav targets, Return to land or dock.
Market: stick or arrow keys to select, Return to buy 1 t, G to sell 1 t.
Trade food from Sluice, ore from Cinder, computers from Helix, and free-port goods from Free Port.

For the original market design comparison and measured baseline, see the
[Elite economy reference](docs/economy-references.md).
