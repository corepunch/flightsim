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

pid, stage = sys.argv[1:]
assert pid.isdecimal() and stage.isdecimal()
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
        for count,total,name in dict.fromkeys(by_count+by_size+[r for r in rows if r[0]>=100 or r[1]>=65536]):
            print("HEAP CLASS",stage,count,total,name,flush=True)
        heap_ok = True
        break
assert heap_ok
