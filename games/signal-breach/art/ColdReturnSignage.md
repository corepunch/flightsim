# Cold Return wayfinding

The signs represent facility navigation, not HUD labels. Use an arrow, a
short destination, and a bay identifier in this order. A smaller maintenance
line is for world detail and isn't required to choose the right route.

| ID | Main lettering | Bay | Role |
|---|---|---|---|
| airlock | AIRLOCK | A-01 | Arrival; pale cyan |
| intake | INTAKE / BYPASS | B-02 | Optional branch toward the player’s right; amber |
| core | THERMAL CORE | C-03 | Main objective; warm amber |
| lift | EXTRACTION / LIFT | D-04 | Exit; mint |

The display letters are original geometric strokes with chamfered bowls,
open counters, increased tracking, and a slashed zero. No font files,
film lettering, or Andromeda assets are used. Lift the pale-white words above
the background rather than depending on color alone. The baked arrow is
rightward only on the bypass sign, so orient that sign from the approach.

Regenerate the four RGB 512 × 100 textures with Pillow from the repository root:

```sh
python3 games/signal-breach/tools/make_cold_return_signs.py
```
