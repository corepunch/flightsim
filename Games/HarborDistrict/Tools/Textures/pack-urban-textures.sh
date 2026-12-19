#!/bin/zsh
# The catalogue records the subject by visual inspection. A photo of a
# single window can have the same source dimensions as an entire building.
set -euo pipefail
zmodload zsh/mathfunc
source_dir=${1:?Pass the extracted buildings-apartments-shopfronts-shutters directory}
out=${0:A:h:h:h}/Art/UrbanTextures
typeset -A edges subjects
edges=(window 64 section 128 facade 256)
while IFS=, read -r file subject rest; do
    [[ $file == file ]] && continue
    subjects[$file]=$subject
done < "$out/sizes.csv"

photos=("$source_dir"/*.png)
if (( ${#photos} != ${#subjects} )); then
    print -u2 "Expected one PNG per catalogue entry"
    exit 1
fi

# Round the aspect ratio to the closest power of two in log space.
rows=()
metadata=$(sips -1 -g pixelWidth -g pixelHeight "${photos[@]}")
for line in "${(@f)metadata}"; do
    IFS='|' read -r photo x y rest <<< "$line"
    file=${photo:t:r}.jpg
    subject=${subjects[$file]:?Missing subject for $file}
    edge=${edges[$subject]:?Unknown subject for $file}
    w=${x##* }
    h=${y##* }
    (( w > 0 && h > 0 )) || exit 1
    ratio=$((int(rint(log2(1.0*w/h)))))
    width=$((ratio < 0 ? edge >> -ratio : edge))
    height=$((ratio > 0 ? edge >> ratio : edge))
    (( width > 0 && height > 0 )) || exit 1
    rows+=("$file,$subject,$w,$h,$width,$height")
done
(( ${#rows} == ${#photos} )) || exit 1

for row in "${rows[@]}"; do
    IFS=, read -r file subject w h width height <<< "$row"
    sips -s format jpeg -s formatOptions 93 -z "$height" "$width" \
        "$source_dir/${file:r}.png" --out "$out/$file" >/dev/null
done
{
    print 'file,subject,source_width,source_height,width,height'
    print -l "${rows[@]}"
} > "$out/sizes.csv"
