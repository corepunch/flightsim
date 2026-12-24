# Arcline migration

Arcline source, assets, launch configuration and build tools come from
[`corepunch/racing@88f8b616`](https://github.com/corepunch/racing/tree/88f8b616870a53e6cebd3441803dca1c47b80d2b).
Use the original repository or the separate history-preserving Git bundle to
recover the complete Racing main history. In the history-preserving import
the second parent is the original Racing commit; squashing or rebasing that
import discards this ancestry.

This is the public source baseline, not a statement about which exact source
produced a particular distributed binary. The original build settings retain
the display name `Arcline`, iOS app identifier `com.corepunch.arcline`,
iOS minimum OS, Info.plist version/build, game data, and Bonjour service. The
former IDE-only Catalyst bundle ID (`com.racing.app.desktop`) remains reserved;
the Make entry points build iOS and tvOS apps. There is no release or storefront change.

## Language

The imported app was Swift. It is now Objective-C, like the rest of the
repository, so one toolchain and one house style cover every game. The port
keeps the Swift type and member names, and it keeps everything a player or a
peer can observe: the saved profile (`profile.v1`) and garage builds
(`garage.build.v1`) read the same, the LAN wire format is bit-identical, and a
track seed generates the same circuit. Previously credited balances and legacy
transaction IDs are preserved; Arcline does not offer real-money purchases.

## Boundary

| Shared now | Game-specific |
| --- | --- |
| `sources/net/packet-core`: the Quake-style 30-bit sequence and ack envelope, reliable batching, acknowledgement tracking, retries, fragment flags and the connectionless marker. | FlightSim's transport and fragmented authoritative snapshots, and Racing's Network.framework socket layer and relayed car poses. Their payloads, protocol versions, lobby discovery and sessions are **not** interchangeable. |
| The [vehicle plugin](../../plugins/vehicle/Vehicle.h) builds chassis and suspension and applies controls to each wheel. | Arcline chooses the car profile, steering model, track recovery and tire forces. |
| The [tracks plugin](../../plugins/tracks/Tracks.h) samples seeded circuits and uses [mesh](../../plugins/mesh/Mesh.h) for road and city geometry. | [TrackLibrary](cgame/track/TrackLibrary.m) chooses stock and career circuits. Arcline supplies the collision layers and car finishes. |
| The engine owns controller discovery, the virtual controller lifecycle, audio session handling and [screen parsing and layout](../../sources/common/ScreenTree.m). | Arcline owns touch mappings, activation and retry policy, racing sounds and the UIKit renderer, including showroom cards and HUD views. |

## Engine integration

The shared [mobile entry point](../../sources/app/mainIOS.m) registers
[ArclineMode](cgame/Arcline.m) through the game manifest and `ArclineRegister`.
[LocalHost](../../sources/app/Host.m) supplies the SceneKit view and calls the
mode before and after physics. Offline recording uses explicit sample times.
The racing controller owns the HUD, virtual controls and pause state.
`FSURL` loads the game’s audio, story and UI from `games/arcline/` in the bundle.

Build with `make ios-simulator GAME=arcline` or `make tvos-simulator GAME=arcline`.
The racing Make targets use the same engine build. The game’s packager retains
the `Racing.app` path and bundle identifier used by existing install and archive tools.

## Next seams

1. Keep the packet envelope stable. Both channel suites exercise loss, duplicate
   traffic and reconnection with two peers. Leave clocks, link interfaces,
   serializers, replication and fragmentation with their respective adapters.
2. Arcline's renderer draws the language's `Toolbar`, `Readout`, `Grid`,
   `UniformGrid`, `Menu` and `View` nodes; its loader rejects `List` and
   `Report`, which only FlightSim draws. Give `ScreenTreeView` rows and report
   blocks before a racing screen needs one, and move a card or control into
   the language when both games would use it, rather than copying it.
3. Put the model-specific flight and vehicle simulation behind a control/tick/
   pose boundary. Do not make collision or visual behavior a property of a
   shared packet. Benchmark and compare local driving before changing the
   ownership of car motion online.

## Verification before retiring Racing

- Build the Racing simulator and device app with Make, and FlightSim's unchanged
  macOS/iOS targets. Inspect both app bundles: own resources, original identifier,
  signing and no files from the other game.
- On iPhone and iPad compare startup, controller display, menus, garage, HUD,
  local races and existing player data with the standalone app. Check a LAN
  race with a host and two peers, reconnection and lap results. Exercise both
  a stale car pose and its return.
- Check for work that exists only on other branches or local checkouts and
  reconcile the live support/privacy site and its Apple-facing URLs. Those
  deployments are independent from the imported main branch. Only consider
  archiving the old repository after its replacement and dependencies are
  verified. Do not delete or redirect anything as part of this import.
