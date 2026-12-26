"""Publish aggregate macOS footprint and VM summary rows only."""
import re
import subprocess
import sys

SAFE_CLASS = re.compile(r"[A-Za-z_][A-Za-z0-9_.$<>:-]{0,95}")
HEAP_ROW = re.compile(r"\s*([\d,]+)\s+([\d,]+)\s+([\d,.]+)\s+([A-Za-z_][A-Za-z0-9_.$<>:-]{0,95})\s*")


def heap_rows(output):
    """Return only count/bytes/average/class from heap's aggregate table."""
    rows = []
    for line in output.splitlines():
        match = HEAP_ROW.fullmatch(line)
        if match and SAFE_CLASS.fullmatch(match.group(4)):
            count, total, average, name = match.groups()
            rows.append(f"{count} {total} {average} {name}")
    return rows


def self_check_heap_parser():
    sample = """COUNT BYTES AVG CLASS_NAME
       1,234 5,678,901 4,601 __NSArrayM
       42 100,000 2,380 NSConcreteData
0x1234 999 10 99 SecretPayload
"""
    rows = heap_rows(sample)
    assert rows == ["1,234 5,678,901 4,601 __NSArrayM", "42 100,000 2,380 NSConcreteData"]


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
assert pid.isdecimal()
assert stage in ("00-ready-before-draw", "01-first-completed-frame")
# No paths, addresses, allocation backtraces, or memory data are published.
size = r"(?:[\d,.]+(?:[ ]?[kKMGT](?:i?B)?|[ ]?B)?|[-–])"
sizes = rf"{size}(?:[ ]+{size})*"
label = r"[A-Za-z_][A-Za-z0-9 _(),+&:-]{0,64}?"
footprint_row = re.compile(rf"(?:{size}[ ]+(?:\([0-9.,% ]+\)[ ]+)*)+{label}|{label}[ ]{{2,}}{sizes}")
vmmap_row = re.compile(rf"{label}[ ]{{2,}}{sizes}(?:[ ]+\([\d.,% ]+\))?")
print(f"Native VM category sample at {stage}", flush=True)
charged = report(
    "footprint", ["-p", pid],
    ("Physical footprint:", "Physical footprint (peak):", "Dirty", "Category", "TOTAL"),
    footprint_row,
)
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
    if rows:
        print("heap aggregate class table (count bytes average class)", flush=True)
        print("\n".join(rows[:40]), flush=True)
        heap_ok = True
        break
if not heap_ok:
    print("heap aggregate class table unavailable or unsupported; no raw output emitted", flush=True)
if not charged:
    sys.exit("No native footprint category rows were available")
