# St. Elian Cathedral · Central Square

**Getting there.** Approach the carved timber door from the existing central square on foot and use Interact. The entrance belongs to the actual surveyed St. Elian footprint, not a second building or a point teleported onto the street. The threshold is at (356.50, 59.00) in the city; the entry stance is 0.95 m outside it. Walk back into the original narthex, face the outside door and interact to resume the city.

**An original place, not a generic box.** A low narthex opens onto a tall processional nave. The two lower side aisles pass beyond clustered stone piers and a triforium. Under each pointed bay, three-point quadratic segments and crossing ribs meet at a carved boss. The cross aisle reaches two real projecting transept chapels within the existing exterior wings. Ahead are a two-step sanctuary, altar, stone-and-oak reredos and original compass-rose window. The west and east aisles and chapels are walkable; upper windows and vaults are architecture, not invented playable floors.

**Stock Quake III assets.** `tools/build-st-elian.py` authors the room in metres and uses the ordinary Q3Map2 BSP, VIS and four-bounce light passes at 32 units/m. Its 16 oak pews are original `misc_model` geometry compiled into world model 0 with per-vertex baked light; their fitted player clips are part of the BSP. The vault is curved Q3 patch geometry, not a picture of a ceiling. The normal shared BSP loader chooses the content-verified adaptive patch grid; no game-specific shader or bespoke renderer. Eight original local tiling textures are 128² or 256². Pew surfaces reuse the oak texture rather than shipping a duplicate.

**Light from the architecture.** Paired warm sources sit just inside five actual lancet bays; the opposite glazing admits cooler fill. The arcade piers, pews and projecting chancel screen interrupt that light in Q3Map2. Four indirect bounces keep the side aisles readable without flattening the marble and timber into one yellow value. These sources bake into the five lightmaps and the pew vertex colors, not fifteen live SceneKit lights. Stone and floor charts keep their 256² budget.

**Ownership and verification.** The manifest only refers to checked local material roles. The exterior simulation pauses and detaches its renderer while the public interior is open; exiting restores the same world, not a newly invented simulation. The same transition also serves Grand Meridian: each address retains its own identifier, entrance, collision, materials and HUD name.

To reproduce the art, use the repository's pinned BSP cook dependencies and its normal q3map2 executable:

```sh
python3 games/harbor-district/tools/build-st-elian.py --q3map2 /path/to/q3map2 --out /tmp/elian-cook
make terrain-assets GAME=harbor-district
make -f games/harbor-district/tests/Checks.mk grand-meridian-review st-elian-review
```

The native route uses ordinary game input for the nave, crossing, side aisles, both projecting chapels, sanctuary and return. It records actual frame buffers, checks the same paused exterior-state bytes at each stop and verifies that the outdoor clock resumes after the doorway. Indoor positions are reported in engine coordinates (+Y up, -Z into the nave).

The cathedral landing sits 2.57 m past the inner threshold so the normal third-person lens can see the vestibule instead of the player’s back. The authored landing requires a clear full-body sweep from the threshold. Only returning to the original door can exit.
