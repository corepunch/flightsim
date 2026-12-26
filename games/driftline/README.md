# Driftline

Start on foot at Drift Station with 600 CR and a Kite. Six ships occupy the
main hangar. Each outpost has two dealers, including one model sold only
there. The sector starts with 14 physical ships across 10 flyable models.

| Outpost | Exclusive ship | Hold | Speed | Price |
|---|---|---:|---:|---:|
| Sluice Depot | Rook shuttle | 12 t | 132 | 950 CR |
| Cinder Yard | Talon freighter | 30 t | 116 | 4,100 CR |
| Helix Lab | Shrike scout | 3 t | 202 | 1,750 CR |
| Free Port | Omen blockade runner | 16 t | 172 | 4,450 CR |

Inspect an unowned ship or visit a shipyard. Compare the selected ship
with your current fittings, then press G to target a remote seller or
parked ship. Return buys or switches a local ship. Left and right switch
between ships and refitting. An active bounty keeps navigation priority.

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
Market: up/down selects goods. Left/right cycles through 1 t, 5 t and MAX.
Check the quantity and total before pressing Return to buy or G to sell.
The market starts at 1 t each time you open it.
Trade food from Sluice, ore from Cinder, computers from Helix, and free-port goods from Free Port.

For the original market design comparison and measured baseline, see the
[Elite economy reference](docs/economy-references.md).
