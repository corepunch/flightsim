#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
make -j6 macos GAME=harbor-district
exec build/HarborDistrict.app/Contents/MacOS/KestrelFrontier
