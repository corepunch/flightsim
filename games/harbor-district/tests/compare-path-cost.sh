#!/bin/bash
# Same cooked candidate map, machine, source compiler and review in both runs.
set -euo pipefail
jobs=$(getconf _NPROCESSORS_ONLN) || jobs=1
path=games/harbor-district/cgame/HPedestrians.m
scratch=$(mktemp -d "${TMPDIR:-/tmp}/harbor-path-profile.XXXXXX")
cp "$path" "$scratch/candidate.m"
trap 'cp "$scratch/candidate.m" "$path"; rm -rf "$scratch"' EXIT
# Specific verified preceding main commit, not a mutable branch name.
git fetch --no-tags --depth=1 "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}.git" 73eece2c2681ac5b5b5db05dbb9abc21f7ab6f94
git show "FETCH_HEAD:$path" > "$path"
make -s -j "$jobs" -f games/harbor-district/tests/Checks.mk review=PathCostReview build/HarborChecks/Reviews/PathCostReview/review
for j in 1 2 3; do HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/PathCostReview/review | grep '^ROUTE PROFILE:' >> "$scratch/base.log"; done
cp "$scratch/candidate.m" "$path"
make -s -j "$jobs" -f games/harbor-district/tests/Checks.mk review=PathCostReview build/HarborChecks/Reviews/PathCostReview/review
for j in 1 2 3; do HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/PathCostReview/review | grep '^ROUTE PROFILE:' >> "$scratch/new.log"; done
cat "$scratch/base.log" "$scratch/new.log"
python3 - "$scratch/base.log" "$scratch/new.log" <<'PY'
import sys,statistics
rows=[]
for file in sys.argv[1:]:rows.append([dict(x.split('=',1) for x in l.split()[2:]) for l in open(file)])
keys=['calls','failures','trips','peak','travel','digest']
assert all([r[k] for k in keys]==[rows[0][0][k] for k in keys] for rr in rows for r in rr),rows
for k in ('avg_ms','p95_ms','p99_ms','max_ms'):
    a,b=(statistics.median(float(r[k]) for r in rr) for rr in rows)
    print(f'{k}: preceding {a:.4f}, candidate {b:.4f}; {(b/a-1)*100:+.1f}%')
print('PASS: identical actual route/visit/travel digest over 3 repeated matched native workloads.')
PY
