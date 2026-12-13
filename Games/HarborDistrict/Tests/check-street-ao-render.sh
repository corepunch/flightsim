#!/bin/bash
# Mac GPU check for static vertex AO, with directional shadows off for A/B frames.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-street-ao.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="Games/HarborDistrict"
out="${1:-$dir}"
mkdir -p "$out"
bash "$base/Tests/build-review.sh" "$dir" StreetAOReview
"$dir/review" "$out"
python3 - "$out" <<'PYTEST'
from pathlib import Path
import sys
from PIL import Image, ImageChops, ImageStat

out = Path(sys.argv[1])
a = Image.open(out/"Harbor-AO-Alley.png").convert("RGB")
b = Image.open(out/"Harbor-AO-AlleyControl.png").convert("RGB")
before = b.crop((int(.32*b.width),int(.62*b.height),int(.68*b.width),int(.92*b.height)))
after = a.crop((int(.32*a.width),int(.62*a.height),int(.68*a.width),int(.92*a.height)))
darker = brighter = 0
for covered, baseline in zip(after.getdata(),before.getdata()):
    delta = sum(baseline)-sum(covered)
    darker += delta > 20
    brighter += delta < -20
assert darker > 2500 and darker > 8*brighter, (darker, brighter)
assert ImageChops.difference(a,b).getbbox() is not None
print(f"PASS: {darker} alley pavement pixels darken with vertex AO alone (sun shadow maps off).")

def section_ratio(shot, rect):
    rendered, control = [
        Image.open(out/f"Harbor-AO-Walls{shot}{suffix}.png").convert("L")
        for suffix in ("", "Without")
    ]
    box = tuple(round(v*s) for v,s in zip(rect,rendered.size*2))
    brightness = [ImageStat.Stat(img.crop(box)).mean[0] for img in (rendered, control)]
    return brightness[0] / brightness[1]

left = section_ratio("Alley",(.05,.12,.28,.59))
right = section_ratio("Alley",(.73,.12,.94,.59))
exposed = section_ratio("Open",(.26,.15,.75,.63))
assert max(left,right) < .57 and exposed > .77, (left,right,exposed)
print(f"PASS: ambient-only wall brightness vs unoccluded: left {left:.0%}, right {right:.0%}, open side {exposed:.0%}.")

def porch_ratio(rect):
    samples = [Image.open(out/f"Harbor-AO-Entrance{suffix}.png").convert("L")
               for suffix in ("", "Without")]
    box = tuple(round(v*s) for v,s in zip(rect,samples[0].size*2))
    brightness = [ImageStat.Stat(img.crop(box)).mean[0] for img in samples]
    return brightness[0] / brightness[1]

back = porch_ratio((.34,.43,.42,.67))
floor = porch_ratio((.34,.73,.60,.77))
street = porch_ratio((.05,.20,.24,.31))
assert max(back,floor) < .68 and street > .73, (back,floor,street)
print(f"PASS: the doorway's back ({back:.0%}) and floor ({floor:.0%}) receive less ambient than exposed brick ({street:.0%}).")

PYTEST
