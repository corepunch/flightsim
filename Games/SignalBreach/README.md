# Signal Breach

## Tactics prototype

Cold Return's private development build opens the original service deck in
turn-based tactics mode. Its pressure lock, switchbacks, machinery bays,
reactor bridge, and extraction lift are the same scene the real-time mode
loads. There is no separate demonstration board. The only 3D additions in
tactics are overlays, unit markers, and actors.

Keep the **red corporal** alive to extraction. Losing the corporal ends the
mission even if the rest of the squad survives. Two green regulars and four
other marines join the corporal. Any marine can advance the route.

Tap a marine, then tap a highlighted square or a robot to preview the order
and its action-point cost. Tap again or use the confirmation button to
commit. Follow the numbered destination cells from the airlock to the
extraction lift. Passing through a marked cell completes the checkpoint;
clearing the robots alone does not finish the mission. End the turn to see
enemy orders. Pinch to zoom and twist two fingers to orbit around the point
between them, even at the same time. Drag from a reachable cell to pick the
marine's facing on arrival; drag elsewhere on the board to pan. Choose
**Next marine** to return to the squad. No virtual stick is needed.

Tiles are 1.5 m, or 48 Quake units using the importer's 32 units per metre.
The real level already has a reactor pit below the bridge; the pit is
scenery, not a second walkable deck. The existing lift remains the
extraction endpoint. There are no additional platforms or imaginary links.

[Architecture and private staging](ARCHITECTURE.md#tactics-prototype) ·
[Original armored soldiers](Models/TACTICS-SOLDIER.md). An ordinary build
still opens real-time Relay 07. The private Cold Return build can open the
old real-time controls with the launch argument `--breach-realtime`.

## Real-time mode reference

Native landscape iPhone action shooter in the FlightSim engine. Cross four linked Relay 07 sectors: Spillway, Pump Works, Foundry and Lift Head. Cross the spillway bridge, turn through the pump yard, traverse the foundry and reach the extraction lift on foot. Each crossing activates the next encounter. Surviving robots continue their pursuit, and clearing a patrol earns supplies. The camera tracks the player at a close, fixed oblique angle. The pulse carbine, scatter lance and arc driver trade range, spread and penetration. Cover stops both sides’ fire.

Destroyed robots drop rotating gold coins. Each sector has one ivory-and-cobalt Skitter that drops a heart. Collect loot by moving over it and spend coins on ammo or repairs in the pause menu. Coins carry across the four sectors of a run.

Open **Weapon upgrades** from the pause shop to tune the equipped weapon.
Range costs 5 then 9 coins. Damage costs 7 then 11 coins. Each tier adds 20%
of the weapon's base stat. Upgrades stay with that weapon throughout the run.

From the FlightSim root:

```sh
make ios-simulator GAME=SignalBreach
```

Install `build/iOS/iphonesimulator-arm64/SignalBreach.app` on an existing iPhone simulator. The prototype uses an independent bundle ID, `com.corepunch.spacefight.signalbreach`. No browser runtime, dependency, or server.

- **Touch.** Left stick moves, **X** shoots, **Y** swaps targets, **A** reloads, the button beside the stick cycles weapons, and **B** pauses.
- **Physical extended controller on iOS.** Left stick moves, **right trigger** shoots, **Y** swaps targets, **B** reloads, **RB** cycles weapons and **Menu** pauses.
- **Mac keyboard.** **WASD** moves, **Space** shoots, **T** swaps targets, **G** reloads, **V** cycles weapons and **Esc** pauses.

The animated reticle tracks the nearest on-screen robot within weapon range and with a clear line of fire. A target chosen with the swap button stays selected while available. When no target is available, the soldier faces the direction of travel and can fire along the last heading. See [targeting and input](ARCHITECTURE.md#targeting-and-input).

## iPhone gameplay references

- **The Lone Ranger (NES)** is the reference for frequent currency drops, rare hearts from identifiable enemies, and paying for healing or ammo. [Konami's manual](https://www.digitpress.com/library/manuals/nes/Lone%20Ranger.pdf#page=4) · [NES Library playthrough](https://takeontheneslibrary.com/finished/163-the-lone-ranger/)
- **Xenowerk** is a reference for the oblique camera and fast combat in dark industrial rooms. [German App Store](https://apps.apple.com/de/app/xenowerk/id969447496)
- **Neon Chrome** is a reference for cyberpunk combat, destructible rooms, and mechanical bosses. [German App Store](https://apps.apple.com/de/app/neon-chrome/id981035758)
- **Space Marshals 2** is a reference for cover, flanking, and mission layouts tuned for touch controls. [German App Store](https://apps.apple.com/de/app/space-marshals-2/id1072737282)

## Route artwork

The Cannon Spike reference informed the oblique view, broad material bands and subdued floors. The Spillway bridge narrows the crossing between two banks, the Pump Works reactor gives players a piece of cover to circle, and a cantilevered crane marks the Foundry rail bay. The [original surface textures](Art/DepotMaterials.md) provide the clean procedural fallback for the [local simulator material study](ARCHITECTURE.md#local-simulator-material-study). The quarter-metre plan grid defines the banks, cover footprints and offset passages for collision and scenery. Sloped housings and open masonry arches break up the skyline. The scenery uses 64 diffuse texels per metre. The Quake III bake uses the weathering in the diffuse textures. The Quake II bake also carries a detail UV channel for procedural chips at exposed edges.

## Baked route lighting

The depot uses a Quake III IBSP v46 file at `Environment/depot.bsp` with
lightmaps embedded in its standard RGB lighting lump. The same layout
exports the brush geometry and quadratic control grids for the Spillway
bridge arch and the cutaway circular pump bay. Q3Map2 bakes direct light from
the moon, work lamps and emissive bulkhead strips, then computes up to eight
radiosity bounces. Moving characters use the nearby live fixtures and the
directional key. The depot uses no ambient fill. The material shader cools weak bounced light and lifts the brighter fixture pools without tinting emissive lenses; distant steel-green haze separates silhouettes.

The bulkhead strips cast pools across the gate approaches and side walls.
Keep space between fixtures so the illumination falls away across the route.
In Pump Works, aimed work lamps pick out the intake, east-side machinery,
and Foundry approach. The reactor's green spill stays close to the plinth
and the service lanes between fixtures fall back into moonlight.
The floor-to-wall kick plates and metal caps sit below the gameplay trace
plane.

Movement and weapon traces read collision brushes from the same BSP.
The depot uses player-clip volumes to keep characters out of the canals.
The bridge arch and circular pump bay are rendered as patches. The bridge
rail below the arch provides a solid collision brush.

Run the bake from the repository root with Pillow installed and the
`q3map2` executable from NetRadiant. The development build used
NetRadiant revision `c00084bc741a16438e9257dc5a64da989085532f`.
[NetRadiant source](https://github.com/xonotic/netradiant)

```sh
python3 Games/SignalBreach/Tools/bake-depot.py --q3map2 /path/to/q3map2
```

The default lightmap spacing is 25 cm. For a higher-resolution bake at
12.5 cm, pass `--lightmap-density 2` and rebuild the app.

```sh
python3 Games/SignalBreach/Tools/bake-depot.py --q3map2 /path/to/q3map2 --lightmap-density 2
make ios-simulator GAME=SignalBreach
```

The bake replaces `Environment/depot.bsp`. Add `--output /tmp/depot-2x.bsp`
to compile a preview file for comparison. To switch the bundled level back
to standard density, rerun the default bake and rebuild the app.

Pass `--export-dir /tmp/depot-baseq3` to keep the editable map and its
staged assets for Radiant. Use `--tools /path/to/quake2-tools` to build
the Quake II version, with JPEG lightmaps by default. [BSP compiler notes](../../Tools/BSP/README.md)

## Engine boundaries

The normal FlightSim iOS target, Host frame clock, GameView, SceneKitRefresh, Metal, SpriteKit screen tree, GameController input and audio/particle services are shared. Signal Breach registers a local-only game mode with EngineRegistry; the app does not open a flight LAN session or fake infantry through the ship replication protocol. Rules are deterministic C in `Game/`; `Native/` binds snapshots to the engine renderer and input.

The [enemy production guide](Models/README.md#enemy-design-and-production) covers reference study, modeling, UV paint and rebaking, rigging, runtime integration, and verification.

The animated [CC0 soldier](Models/README.md#usdz-export-for-the-soldier) uses USDZ and one skinned armature. The soldier can move while facing a locked target. Weapons follow the wrist position.

`Native/BreachEffects.m` draws weapon-colored streaks with Kestrel Frontier’s procedural bolt texture. Muzzle and impact flashes pair `star_06` with `flare_01` from the CC0 [Kenney Particle Pack](https://kenney.nl/assets/particle-pack). Robot explosions play the same fire-to-smoke flipbook as Kestrel Frontier, sized for the arena and the robot. The [art preparation script](../../Tools/Art/prepare_explosion.py) converts Unity Labs’ 25-frame Houdini render to `Resources/Particles/explosion.png` while preserving the original color and alpha.

The [robot lineup](Models/README.md#robot-lineup) uses original skinned USDZ models. The Titan walks with four-legged IK, Skitter and Sentry fly with articulated wings, and the Roller spins its armored shell as it travels. Each locomotion class draws a pose from the arena rules. The enemy specs choose attack behavior independently.

`Native/BreachActorShadow.m` projects character and robot shadows along the depot key light onto the floor. Each actor supplies volumes from its current pose.

```sh
make -f Tools/UnitChecks.mk check-breach-rules
```
