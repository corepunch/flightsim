#!/bin/bash
# Compile the production renderer against the same WorldScene used by the app.
set -euo pipefail
binary="build/HarborChecks/Reviews/$2/review"
make -j4 -f games/harbor-district/Tests/Checks.mk review="$2" "$binary"
cp "$binary" "$1/review"
