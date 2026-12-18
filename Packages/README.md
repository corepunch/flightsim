# Packages

A package adds one kind of play to the engine: flight, space, terrain,
missions, a campaign. The engine in `Sources/` knows none of them; a game
in `Games/` lists the packages it needs, and the build links only those.
[ENGINE-PLAN.md](../ENGINE-PLAN.md) describes where this is going.

```
Packages/<Name>/
  package.json   { "name": "flight", "depends": ["…"], "tickRate": 30 }
  <Name>.h       the package's public contract
  <Name>.m       <Name>Register(EngineRegistry *): what the package adds
  Game/          server-side code: compiled with the game modules' Foundation-only
                 flags, so it cannot reach rendering
  Client/ Render/ UI/
                 engine-side code: compiled with the engine's flags
```

A game names packages in `game.json`, and inherits its base's:

```json
{ "title": "Crosswind 1944", "base": "KestrelFrontier", "packages": ["terrain"] }
```

`Tools/packages.py` resolves the list. It walks each game's `base` chain,
adds every package's `depends`, and rejects a missing package or a cycle.
It then writes `EngineRegisterPackages` (`build/Native/Packages.m`, and
`Packages.m` under `build/iOS/` for the iOS app). That function calls each
package's `<Name>Register`, dependencies first, then each game module's
`<Game>Register`, before the engine starts. Everything links statically:
the Mac app gets every game's packages, the iOS app its default game's.

| Package | Depends on | Used by |
|---|---|---|
| flight | | Kestrel Frontier and the games built on it |
| space | flight | Kestrel Frontier |
| mission | | Kestrel Frontier |
| campaign | mission | Kestrel Frontier |
| terrain | | Crosswind 1944 |
