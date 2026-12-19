#!/bin/zsh
# Keep the full photograph and record the aspect a wall needs to restore.
set -euo pipefail
source_dir=${1:?Pass the extracted buildings-apartments-shopfronts-shutters directory}
out=${0:A:h:h:h}/Art/UrbanTextures
photos=("$source_dir"/*.png)
size=256
mkdir -p "$out"

for photo in "${photos[@]}"; do
    sips -s format jpeg -s formatOptions 93 -z "$size" "$size" "$photo" \
        --out "$out/${photo:t:r}.jpg" >/dev/null
done

sips -1 -g pixelWidth -g pixelHeight "${photos[@]}" | awk -F '|' -v size="$size" '
    BEGIN { print "file,source_width,source_height,width,height" }
    {
        sub(/^.*\//, "", $1)
        sub(/\.png$/, ".jpg", $1)
        sub(/^pixelWidth: /, "", $2)
        sub(/^pixelHeight: /, "", $3)
        print $1 "," $2 "," $3 "," size "," size
    }
' > "$out/sizes.csv"
