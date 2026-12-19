#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
make -j6 macos GAME=HarborDistrict
exec build/HarborDistrict.app/Contents/MacOS/KestrelFrontier
