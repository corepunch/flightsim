#!/bin/bash
# Publish shared mesh changes to every shipped body and both detail levels.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B Tools/cook-panel-sedan.py Data/Vehicles
python3 -B Tools/cook-panel-sedan.py Data/Vehicles/Lineup --lineup
python3 -B Tools/cook-buses.py
