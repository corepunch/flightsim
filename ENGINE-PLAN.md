# One engine, packages and games

A design for review. The goal is a shared engine, in the way Unity is shared: the
engine knows nothing about any one game, packages add a kind of play ("flight",
"vehicle", "mission"), and a game is a folder that names its packages, carries
its content and, when it needs to, a little code of its own.

Decisions already taken: Arcline moves fully onto the engine; packages are code
modules plus data (no entity-component scene format); packages are linked
statically.

## Where things stand

| | Engine (`Sources/`) | Arcline (`Games/Racing/`) |
|---|---|---|
| App shell, frame loop | `Host`, `GameView` | `AppDelegate`, `GameViewController` |
| Console and config | cvars and commands | launch arguments read from `NSUserDefaults` |
| Net | `NetChannel`, `NetMsg`, deltas, UDP/loopback/GameKit, LAN discovery | its own `NetChannel`, `NetMsg`, `NetProtocol`, transports, `LANBrowser` |
| Simulation | `Server` runs a game module through the C `GameAPI`; `Client` predicts | `GameScene` runs SceneKit physics on each device; peers relay car poses |
| Screens | screen trees drawn by SpriteKit (`UIScreenView`) | the same trees drawn again by UIKit (`ScreenTree.m`, `Components.m`) |
| Input, audio, store, profile | `Input`, `GameAudio`, `Shop`, `Story` progress, Game Center | `InputManager`, `GameAudio`, `ArclineStore`, `Profile` |

The engine is also not game-neutral. Flight is spread through its core:

- `Shared.h`: `ShipMove.c`, `ShipParams`, `ShipDef`, `CapitalDef`, and an
  `EntityState`/`PlayerState`/`UserCmd`/`GameEvent` with throttle, shields,
  subsystems, pitch/yaw/roll, bolts and torpedoes.
- `Refresh.h`: bolts, muzzle flashes, shield flashes, the cockpit and its displays.
- `Input/FlightControls.m`, `Refresh/FlightCamera.m`, `Refresh/HUD.m`, and in
  `Render/`: ships, capitals, exhaust, cockpit, flight instruments, space sky, terrain.

About 8,000 lines of the engine belong in packages. About 5,000 of Arcline's
15,000 lines (net, the UIKit screen renderer, the app shell, audio, input and
store) duplicate engine services and go away.

## Target layout

```
Engine/                      the shared engine (today's Sources/, without flight)
  Core/                      file system and search path, cvars and commands, L10n,
                             JSON readers, geometry and math         (Shared + Common)
  App/                       Host, platform views, Game Center, cloud saves, StoreKit
  Net/                       channel, bit codec, field-table deltas, transports, LAN, lobby
  Server/  Client/           run a game module; snapshots; prediction through a package hook
  Refresh/  Render/          facade and SceneKit backend: models, entities, camera,
                             particles, post, sky, entity views registered by packages
  UI/                        screen trees, skin, SpriteKit renderer, generic screens
                             (menu, settings, server browser, lobby, loading, pause, report)
  Input/  Audio/  Shop/
Packages/
  Flight/                    ShipMove and ship definitions, flight controls and camera,
                             flight HUD, ship view, exhaust, cockpit, instruments, bolts
  Space/                     capitals and their parts, asteroids, space sky
  Terrain/                   heightfield terrain and trees
  Mission/                   the objectives runtime (today's Sources/Mission)
  Campaign/                  story, progress, briefing, debrief, hangar
  Vehicle/                   car physics, designs, meshes, garage builds, garage screens
  Tracks/                    track definitions, paths, meshes, procedural scenery
Games/
  KestrelFrontier/           packages: flight, space, mission, campaign; Game/ module
  Crosswind1944/             base KestrelFrontier; adds terrain
  EmberReach/                base KestrelFrontier
  Arcline/                   packages: vehicle, tracks; Game/ module (race rules, AI, economy)
```

The products stay as they are: `KestrelFrontier.app` with the three flight games,
and `Arcline.app` with its own bundle ID, store items and saves.

## Packages

A package is a folder with a manifest, one header, and code split by where it runs:

```
Packages/Flight/
  package.json      { "name": "flight", "depends": [], "tickRate": 30 }
  Flight.h          the package's public contract
  Game/             runs inside the game module on the server (no rendering)
  Client/           prediction, input actions, camera, HUD contributions
  Render/           entity views and effects for the SceneKit backend
  UI/screens/       screen trees the package adds
  Data/  Strings/   default data and catalogue keys, on the search path below the game
```

The split follows Unreal's plugin modules (Runtime, Editor and so on): code that
runs on the server must not link rendering, so a dedicated server or a headless
check can link `Game/` alone. Dependencies are by name, as in Unity's package
manifest; the build refuses a cycle or a missing package.

`game.json` gains a `packages` list. A game with a `base` inherits its base's
packages and may add more:

```json
{ "title": "Crosswind 1944", "base": "KestrelFrontier", "packages": ["terrain"] }
```

### Registration

Packages are linked statically, so registration is a generated function. The
Makefile reads the game's package list and writes `build/<product>/Packages.m`.
That file calls each package's `FlightRegister(EngineRegistry *)` in
dependency order. A package registers:

- **Entity kinds**, by name (`flight.fighter`, `space.capital`, `vehicle.car`).
  A kind brings its component's net field table, its entity view for the
  renderer and its HUD contribution. Names map to small numbers through
  configstrings, so the wire format does not depend on link order.
- **A move function** for client prediction (Quake's `Pmove`): `ShipMove` for
  flight; for cars, a correction blend, because SceneKit physics is not deterministic.
- **Input action sets**: flight's pitch/yaw/roll/throttle/fire/boost; the
  vehicle's steer/gas/brake/handbrake. The engine maps devices and the
  `GCVirtualController` layout to actions from bindings data.
- **Events and effects**: `flight.bolt`, `flight.muzzle`, `vehicle.skid`, each
  with a payload field table and a client handler.
- **Screens, views and models**: screen trees, `View` node content (the 3D
  showroom, the tactical map), screen models built from facts.
- **Cvars and commands**, as today.

A game module stays one C entry point, `GetGameAPI`, and is registered under its
game's name. With static linking on macOS too, the per-game dylibs go away. A
consequence is that `Sources/Shared` no longer needs a separate copy in every
image, so it can hold Objective-C classes. Most of Arcline's types are
Objective-C classes, so this matters.

## The snapshot becomes generic

This is the hard part, and it follows Quake 3's field tables (`netField_t`):
a struct is described once as a list of named fields with offsets and bit
widths. The codec delta-compresses any described struct against its
predecessor.

- **EntityState** keeps a core that every game has: number, kind, model, team,
  flags, origin, velocity, orientation, scale. A package's component follows it
  as bytes described by the kind's field table. Flight's component is throttle,
  hull, shield, target, cargo, stealth range and dead parts. A car's component
  is steer, wheel spin, suspension, boost and lap progress.
- **PlayerState** keeps the core (entity, model, team, alive, stats, command
  time and sequence). The package adds a move state and its parameters with a field table:
  `ShipMoveState` plus `ShipParams`, or a car's pose and design numbers.
- **UserCmd** becomes sequence, msec, 32 buttons, an impulse and six analog axes.
  The package names the axes and buttons; the engine only carries them.
- **GameEvent** keeps type, entity, position, velocity and team; the payload is a
  package field table.
- The **tick rate** comes from the game's packages: 30 Hz for flight, 60 Hz for
  cars (matching Arcline's physics today).

Unit checks round-trip every registered table, check deltas against
zero and against themselves, and pin a few byte layouts so a field change is a
deliberate protocol bump. `GAME_API_VERSION` and the LAN protocol version go up once.

## Arcline on the engine

- **Simulation.** The vehicle package's game side runs the race. The plan in
  `Games/Racing/docs/authoritative-lan-prototype.md` is the host-authoritative model the
  engine already uses: peers send controls, and the host steps SceneKit vehicle
  physics in a headless `SCNRenderer` at 60 Hz and sends snapshots. Single
  player is the same game module over loopback, as for the flight games.
- **Screens.** Arcline's trees in `Resources/UI/screens` already use the shared
  language. They switch to the SpriteKit renderer, and the 3D showroom, garage and
  track preview fill `View` nodes. The UIKit `ScreenTree.m` and `Components.m` are
  deleted.
- **HUD.** The engine HUD with the vehicle package's contributions (position,
  speed, lap, minimap, the controls line).
- **Services.** Engine input, audio, console (launch arguments become cvars:
  `+set autostart 1 +set track 2`), L10n, Shop for the dealer, garage and tuning
  (the checkout rules in `ShopCore` are shared already), Game Center and StoreKit.
- **Saves.** A one-time migrator reads `profile.v1` and `garage.build.v1` into
  the engine's save, unit-tested on a fixture written by the shipped app.

## Phases

Every phase leaves all four games building and playable, and the unit checks
within their 10-second budget. Each ends with side-by-side screenshots against
the phase before.

| # | Phase | Size | Done when |
|---|---|---|---|
| 0 | **Package plumbing.** Manifest format, `packages` in `game.json`, Makefile composes sources and generates registration; game modules link statically on macOS. Nothing moves yet. | S | Identical apps, identical screenshots. |
| 1 | **Carve out Flight.** Move flight code into `Packages/Flight`; add the registries (entity views, HUD contributions, action sets, move hook, events). Rename `Sources/` to `Engine/`. | L | An empty `Games/Sandbox` with no packages boots to its menu and loads an empty level: the engine builds without flight. Flight games unchanged. |
| 2 | **Generic snapshot.** Field tables; core plus component `EntityState`, `PlayerState`, `UserCmd`, `GameEvent`; tick rate from packages. | L | Round-trip checks for every table; a LAN match between two devices. |
| 3 | **Space, Terrain, Mission, Campaign** become packages. | M | Ember Reach and Crosswind 1944 run with exactly their packages. |
| 4 | **Arcline joins as a game folder.** `Games/Racing` becomes `Games/Arcline` with `Packages/Vehicle` and `Packages/Tracks`; it adopts engine Core, Input, Audio, Shop, StoreKit, Game Center and the save migrator. Its own loop and screens stay for now. | M | A shipped profile migrates; screenshots unchanged. |
| 5 | **Arcline's screens** on the SpriteKit renderer. | M | Every Arcline screen side by side with today's. |
| 6 | **Arcline's race** on Host, Server and Client; Arcline's own net code is deleted. | L | `-driver rival` lap times match today within tolerance; a LAN race between two devices. |
| 7 | **Documentation.** ARCHITECTURE, AGENTS, Games/README, and a PACKAGES.md on writing a package. | S | |

## Open questions

1. **macOS dylibs.** Static linking ends swapping a rebuilt game module without
   relinking the app. Nothing uses that today. Drop it? (Recommended.)
2. **Arcline LAN compatibility.** Phase 6 changes Arcline's protocol, so the new
   app cannot race the shipped one on a LAN; the handshake would say "update
   required". Acceptable?
3. **Arcline authority.** Go straight to host-authoritative races in phase 6, or
   first carry today's model (each device simulates its own car) through the
   engine and switch later? The second option is less risky for feel. The first is
   less work overall and closes the cheating gap.
4. **The rename.** Phase 1 renames `Sources/` to `Engine/` (git follows the
   moves). Keep the old name instead to keep diffs small?
