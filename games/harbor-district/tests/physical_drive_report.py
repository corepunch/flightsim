#!/usr/bin/env python3
"""Verify one dedicated physical-device drive log; callback timing is not display FPS."""
import argparse
import json
import math
import re
import sys
from pathlib import Path


def summarize(path, revision, map_receipt, pid):
    if (not re.fullmatch(r"[a-f0-9]{40}", revision or "") or
            not re.fullmatch(r"[a-f0-9]{64}", map_receipt or "") or type(pid) is not int or pid <= 0):
        raise ValueError("expected exact reviewed revision, map receipt and live launch PID")
    records = [json.loads(s) for s in path.read_text().splitlines() if s.strip()]
    if len(records) < 3 or records[0].get("event") != "start":
        raise ValueError("missing start or sustained observation")
    start, *rows = records
    if not re.fullmatch(r"(?:iPhone|AppleTV)[0-9]+,[0-9]+", start.get("machine", "")) or not re.fullmatch(r"[a-f0-9]{40}", start.get("build", "")) or "physical game callback" not in start.get("runtime", ""):
        raise ValueError("not a physical signed dedicated device run; Mac/simulator fixture rejected")
    if start["build"] != revision:
        raise ValueError("unexpected build revision")
    if type(start.get("pid")) is not int or start["pid"] != pid:
        raise ValueError("physical log does not belong to the independently observed dedicated launch PID")
    if type(start.get("wallEpochSec")) not in (float, int) or not math.isfinite(start["wallEpochSec"]) or start["wallEpochSec"] <= 0:
        raise ValueError("missing actual process start clock for trace correlation")
    if start.get("bundle")!="com.corepunch.harbor.perfcheck" or start.get("captureOnly") is not False:
        raise ValueError("not a dedicated sustained timing run; frame capture excluded")
    if not re.fullmatch(r"[a-f0-9]{64}",start.get("mapReceipt","")) or start["mapReceipt"]!=map_receipt:
        raise ValueError("unexpected or missing exact map receipt")
    if str(start.get("hour")) not in ("12","22"):
        raise ValueError("expected controlled day or night")
    keys = ("wallSec", "simSec", "routeNext", "passed", "drivenM")
    def stat(sample):
        vals=[sample[k] for k in ("p50ms","p95ms","maxms")]
        if not (sample["n"] > 0 and all(math.isfinite(x) for x in vals) and 0 < vals[0] <= vals[1] <= vals[2] and 0 <= sample["above50ms"] <= sample["n"]):
            raise ValueError("invalid native callback statistics")
    for idx, row in enumerate(rows):
        if not all(math.isfinite(row[k]) for k in keys):
            raise ValueError("incomplete or nonfinite observation")
        if idx and any(row[k]+.002 < rows[idx-1][k] for k in keys):
            raise ValueError("nonmonotonic journey")
        if idx < len(rows)-1 and row.get("event")!="window":
            raise ValueError("unexpected event before completion")
        if row["fleet"]<=1 or row["peds"]<=0:
            raise ValueError("missing ambient population")
        if row["damage"]!=0:raise ValueError("player collision observed during route")
        if not (math.isfinite(row["processPhysMiB"]) and row["processPhysMiB"]>0 and
                math.isfinite(row["metalTotalAllocatedMiB"]) and row["metalTotalAllocatedMiB"]>0):
            raise ValueError("missing physical process or Metal allocation metrics")
        if not row.get("selectedLOD") or row["processPhysMiB"] <= 0 or row["metalTotalAllocatedMiB"] <= 0:
            raise ValueError("missing renderer or footprint observation")
        stat(row["window"])
    end=rows[-1]
    if end.get("event")!="arrived" or end["passed"]!=4 or not 3200<=end["drivenM"]<=3890 or abs(end["speed"])>=.5 or end["damage"]!=0:
        raise ValueError(f"rejected journey: status={end.get('event')} gates={end['passed']} distance={end['drivenM']:.1f}")
    stat(end["all"])
    if end["all"]["n"]!=sum(x["window"]["n"] for x in rows):
        raise ValueError("missing callback window")
    if {r["passed"] for r in rows} != {0,1,2,3,4}:
        raise ValueError("incomplete checkpoint observations")
    if end["wallSec"] < 120 or len(rows)<20:
        raise ValueError("insufficient sustained observations")
    low_high=lambda k:[min(r[k] for r in rows),max(r[k] for r in rows)]
    lod=rows[0]["selectedLOD"]
    if any(set(r["selectedLOD"])!=set(lod) for r in rows):
        raise ValueError("LOD counters changed mid-run")
    return dict(hardware=start["machine"], pid=start["pid"], processStartEpochSec=start["wallEpochSec"], revision=start["build"], mapReceipt=start["mapReceipt"], hour=start["hour"], gpu=start["gpu"], os=start["os"], distanceM=round(end["drivenM"],1), wallSeconds=round(end["wallSec"],2), simulationSeconds=round(end["simSec"],2), gameCallbackMs=end["all"],
      processFootprintMiB=low_high("processPhysMiB"), totalMetalAllocatedMiB=low_high("metalTotalAllocatedMiB"),
      activeCars=low_high("fleet"), activePeople=low_high("peds"), carsWithin80m=low_high("carsIn80m"), peopleWithin80m=low_high("pedsIn80m"),
      thermal=sorted({r["thermal"] for r in rows}), battery=[[r["batteryState"],r["batteryLevel"]] for r in (rows[0],end) if "batteryState" in r],
      selectedLOD={k:[min(r["selectedLOD"][k] for r in rows),max(r["selectedLOD"][k] for r in rows)] for k in lod},
      caveat="Callbacks are not display presentations; total Metal allocations are not texture memory. Use Instruments attached to this test process for real present/GPU/resource metrics.")


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("--revision",required=True);p.add_argument("--map-receipt",required=True);p.add_argument("--pid",type=int,required=True,help="Actual dedicated process PID from its live launch receipt");p.add_argument("capture",type=Path,nargs="+");args=p.parse_args()
    failed=False
    for f in args.capture:
        try: print(json.dumps(summarize(f,args.revision,args.map_receipt,args.pid), indent=2))
        except (ValueError,TypeError,KeyError,OSError) as exc: print(f"REJECT {f.name}: {exc}",file=sys.stderr);failed=True
    sys.exit(failed)
