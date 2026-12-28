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

## Choose a living

* **Mine Cinder Drift.** Use T to select the belt. Press V to switch from
  guns to mining and transport. Green radar contacts mark deposits. Aim
  at a rock within 140 m, press X to cut throttle, slow to 25 m/s or less
  and hold Space. Each second loads one tonne. Sell minerals or alloys at
  the market. Radioactives attract customs attention outside Free Port.
* **Steal a ship.** Approach a dealer hull on foot. Return inspects it.
  Holding Space for two seconds steals it, adds three wanted stars and
  costs 20 reputation with the local faction. Your former ship stays put.
* **Take a prize.** Use short bursts to bring an ordinary pirate down to
  50% hull or less. Its engines fail but its gun still works. Press V, aim
  at the pirate under the same limits as mining and hold Space for two
  seconds. You beam aboard the damaged fighter and gain two wanted stars.
  A tug takes your former ship to the station named in the notification.
  The yard can plot a course back to it. Named bounty targets require a kill.

You can own one ship of each model. A transfer needs room for all your
cargo. Breaking aim or releasing Space cancels progress. V switches back
to guns. On a gamepad, B switches modes in flight and the right trigger
fires or holds a link. The shipyard lists each model’s gun, projectiles
per shot, damage, firing interval, range and spread.

Press H to check standing with Concord, the Miners’ Union and the Syndicate.
Completing jobs helps the issuer. Abandoning them hurts. Clearing deposits
helps the Union. Smuggling earns Syndicate favor at Concord’s expense.
Every five points shift new contract rewards by one percent, up to 20%
in either direction. Accepted payouts stay fixed.

## Build and play

The public source compile does not download licensed files:

```sh
make all GAME=driftline
```

A playable app requires the [verified ts_andromeda pack](../../tools/art/INDUSTRIAL_PROFILES.md)
and six matching station and ship bakes. The authorized [crew runtime pack](art/crew/INTEGRATION.md)
is a separate dependency. Keep both packs and private outputs out of Git.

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
