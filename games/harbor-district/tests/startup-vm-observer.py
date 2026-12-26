"""Publish aggregate macOS footprint and VM summary rows only."""
import re
import subprocess
import sys

SAFE_CLASS = re.compile(r"[A-Za-z_][A-Za-z0-9_.$<>:-]{0,95}")
HEAP_ROW = re.compile(r"\s*([\d,]+)\s+([\d,]+)\s+([\d,.]+)\s+(\S+)")

def heap_rows(output):
    # The non-object row has no type or image suffix. Runtime classes do.
    # Publish numeric totals and a single class token only.
    rows = []
    for line in output.splitlines():
        match = HEAP_ROW.match(line)
        if not match:
            continue
        count, total, average, name = match.groups()
        if not SAFE_CLASS.fullmatch(name) or "0x" in name:
            name = "[unclassified]"
        rows.append((int(count.replace(",","")), int(total.replace(",","")), name))
    return rows

def self_check_heap_parser():
    sample = """COUNT BYTES AVG CLASS_NAME TYPE BINARY
       1,234 5,678,901 4,601 __NSArrayM ObjC Foundation
       42 100,000 2,380 NSConcreteData  ObjC  Foundation
       2 32 16.0 non-object
0x1234 999 10 99 SecretPayload
"""
    assert heap_rows(sample) == [(1234,5678901,"__NSArrayM"),(42,100000,"NSConcreteData"),(2,32,"non-object")]

def report(tool, arguments, headings, row):
    for privilege in ([], ["/usr/bin/sudo", "-n"]):
        try:
            result = subprocess.run(
                [*privilege, f"/usr/bin/{tool}", *arguments],
                capture_output=True, text=True, timeout=35, check=False,
            )
        except subprocess.TimeoutExpired:
            continue
        if result.returncode:
            continue
        rows = []
        for line in result.stdout.splitlines():
            line = line.strip()
            if line.startswith(headings) or row.fullmatch(line):
                rows.append(line)
        if rows:
            print(f"{tool} (filtered aggregate rows)", flush=True)
            print("\n".join(rows), flush=True)
            return any(row.fullmatch(line) for line in rows)
    print(f"{tool} produced no usable aggregate rows", flush=True)
    return False


pid, stage = sys.argv[1:]
isolated = stage in ("before-import", "after-all-imports", "after-release")
assert pid.isdecimal()
assert isolated or stage in ("00-target-before-world", "00-outdoor-CPU-before-draw", "00-ready-before-draw", "01-first-completed-frame")
# No paths, addresses, allocation backtraces, or memory data are published.
size = r"(?:[\d,.]+(?:[ ]?[kKMGT](?:i?B)?|[ ]?B)?|[-–])"
sizes = rf"{size}(?:[ ]+{size})*"
label = r"[A-Za-z_][A-Za-z0-9 _(),+&:-]{0,64}?"
footprint_row = re.compile(rf"(?:{size}[ ]+(?:\([0-9.,% ]+\)[ ]+)*)+{label}|{label}[ ]{{2,}}{sizes}")
vmmap_row = re.compile(rf"{label}[ ]{{2,}}{sizes}(?:[ ]+\([\d.,% ]+\))?")
print(f"Native VM category sample at {stage}", flush=True)
charged = isolated or report(
    "footprint", ["-p", pid],
    ("Physical footprint:", "Physical footprint (peak):", "Dirty", "Category", "TOTAL"),
    footprint_row,
)
if not isolated:
    report(
        "vmmap", ["-summary", pid],
    ("Physical footprint:", "Physical footprint (peak):", "REGION TYPE", "VIRTUAL", "TOTAL"),
    vmmap_row,
)
# Keep the diagnostic external to the renderer and accept only aggregate
# Objective-C class/count/size rows. Raw heap output can include addresses and
# object contents, so it is never printed or retained. This is a separate
# instrumented launch from the scored startup measurements.
self_check_heap_parser()
heap_ok = False
for arguments in (["-sortBySize", "-objc", "-noContent", pid], ["-s", "-objc", "-noContent", pid], [pid]):
    try:
        result = subprocess.run(["/usr/bin/heap", *arguments], capture_output=True,
                                text=True, timeout=35, check=False)
    except subprocess.TimeoutExpired:
        continue
    if result.returncode:
        continue
    rows = heap_rows(result.stdout)
    if len(rows) >= 10:
        print("heap aggregate class table (count bytes class)", flush=True)
        by_count = sorted(rows, reverse=True)[:45]
        by_size = sorted(rows,key=lambda r:r[1],reverse=True)[:45]
        print("HEAP SUMMARY",stage,"rows",len(rows),"blocks",sum(r[0] for r in rows),"bytes",sum(r[1] for r in rows))
        target = {"NSNumber", "NSConcreteValue", "CAKeyframeAnimation", "C3DKeyframedAnimation", "C3DAnimationNode", "C3DModelTarget"}
        for count,total,name in dict.fromkeys(by_count+by_size+[row for row in rows if row[2] in target]):
            print("HEAP CLASS",stage,count,total,name,flush=True)
        heap_ok = True
        break
if not heap_ok:
    print("heap aggregate class table unavailable or unsupported; no raw output emitted", flush=True)
if not heap_ok and (isolated or stage=="01-first-completed-frame"):
    sys.exit("No usable class attribution from native heap")
if not charged:
    sys.exit("No native footprint category rows were available")
