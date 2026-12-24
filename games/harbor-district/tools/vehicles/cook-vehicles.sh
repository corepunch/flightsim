#!/bin/bash
# Publish shared mesh changes to every shipped body and both detail levels.
set -euo pipefail
cd "$(dirname "$0")/../.."
exec python3 -B tools/vehicles/cook-vehicles.py data/vehicles
