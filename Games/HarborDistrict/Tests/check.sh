#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
exec make -j2 -f Games/HarborDistrict/Tests/Checks.mk check
