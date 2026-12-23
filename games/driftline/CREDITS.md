# Driftline credits

## Andromeda textures

Hangar deck, bulkhead, grate, hazard trim, loading-lane, landing-pad and
lamp maps come from Speedy's Andromeda texture pack in
[`resources/ts_andromeda`](../../resources/ts_andromeda).

- Author: Speedy (speeds@bk.ru)
- Site: http://www.planetquake.com/speedy
- Pack notes: [`speedys_andromeda.txt`](../../resources/ts_andromeda/speedys_andromeda.txt)
  and [`speedys_andromeda2.txt`](../../resources/ts_andromeda/speedys_andromeda2.txt)

Selected sources, copied unmodified:

| Hangar use | Andromeda file |
| --- | --- |
| Deck | `andromeda_floors/u_floor_trimmed2.jpg` |
| Bulkhead | `andromeda_walls/u_pan1_55.jpg` |
| Vent | `andromeda_floors/u_floor_gr8_1b.jpg` |
| Hazard trim | `andromeda_trim/u_trm16_1.jpg` |
| Centreline | `andromeda_floors/u_floor_des_mark.jpg` |
| Landing pad | `andromeda_floors/u_floor_pad1.jpg` |
| Cyan lamps | `andromeda_lights/u_lamplong1_blue.jpg` and `_blend` |
| Amber terminal | `andromeda_lights/u_lamplong1_or.jpg` and `_blend` |

The pack is licensed for non-commercial use. Speedy asks for credit and the
site URL, and states that modified textures remain his property. Driftline
keeps the source JPEGs byte-identical and writes separate PBR companion maps.

## Other art

Station and ship interiors are original Quake III brush maps built by
[`build_interiors.py`](art/build_interiors.py). Terminals, crates, helms and
other fittings are separate original prop meshes. The hangar bay mesh is
original, built by [`build_hangar.py`](art/build_hangar.py).
On-foot player, hangar crew and NPC bodies reuse the Harbor District wardrobe
rigs and locomotion clips. [`paint_crew.py`](art/paint_crew.py) recolors those
atlases into flight suits, station jumpsuits and industrial dock kit.
Ships, stations, asteroids and traffic hulls come from the Kestrel Frontier
base pack. Footstep, airlock, trade, contract, shipyard, dock, scan, heat and
jettison cues are original synthesized clips from [`build_audio.py`](art/build_audio.py).
Flight engine and boost loops reuse the shared `resources/audio` files.
