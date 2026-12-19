# Waterfront reference

## Reproduce the reference from the PC EU disc

Use a local installation with lowercase `data/info.zon`, the IDE and IPL
directories under `data/maps` and `models/gta3.img`, or run the following
subshell with `unar`, `unshield` and about 4 GB of free scratch space.
The subshell cleans up the extracted cabinets and model archive on exit.
Keep the review files outside game resources.

```sh
(
  set -eu
  iso="$HOME/Downloads/Grand Theft Auto San Andreas/Grand Theft Auto - San Andreas EU.iso"
  work="$(mktemp -d /private/tmp/sa-waterfront-map.XXXXXX)"
  trap 'rm -rf "$work"' EXIT
  unar -D -q -o "$work" "$iso" data1.cab data1.hdr data2.cab data3.cab data4.cab
  mkdir "$work/game"
  unshield -L -R -d "$work/game" x "$work/data1.cab" '*.ide' '*.ipl' info.zon gta3.img
  python3 -B games/harbor-district/Tools/Props/san-andreas-waterfront-map.py \
    "$work/game" build/HarborChecks/santa-maria-verona.csv \
    --map-json build/HarborChecks/santa-maria-verona.map.json
)
```
