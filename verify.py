"""Cross-check the exported measurements. Python 3, standard library only."""
import csv
import statistics
from pathlib import Path

root = Path(__file__).resolve().parent
def read(name, folder="current"):
    with (root / folder / (name + ".csv")).open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))

def total(rows, key):
    return sum(int(row[key]) for row in rows)

def require(condition, label):
    if not condition:
        raise ValueError(label)

launches = read("cold-launches")
first = [int(x["physical_bytes"]) for x in launches if x["stage"] == "01-first-completed-frame"]
require(len(first) == 3 and statistics.median(first) == 454953728, "first frame")
print("Cold first frames, bytes", first)
turn = read("Harbor-final-turn")
require(len(turn) == 12, "day/night coverage")
for row in turn:
    require(sum(int(row[k]) for k in ("texture_bytes","target_bytes","buffer_allocated_bytes","heap_bytes","unclassified_device_bytes")) == int(row["total_device_bytes"]), "Metal reconciliation")
day = [x for x in turn if x["hour"] == "12"]
tex = read("Harbor-final-textures")
for row, label in [(day[0], "start"), (day[-1], "end")]:
    require(total(tex, label + "_allocated_bytes") == int(row["texture_bytes"]) + int(row["target_bytes"]), "textures")
buf = [x for x in read("Harbor-final-buffers") if x["class"] != "duplicate"]
for field, key in [("count","buffer_count"),("payload_bytes","buffer_requested_bytes"),("allocated_bytes","buffer_allocated_bytes")]:
    require(total(buf,field) == int(day[-1][key]), "buffers " + field)
small = [x for x in buf if x["class"].endswith(".small")]
print("Small buffers after 360 degrees, count/requested/allocated", *(total(small,k) for k in ("count","payload_bytes","allocated_bytes")))
models = read("Harbor-models-by-owner")
require(total(models, "total_bytes") == 68634082, "model data")
land = read("Harbor-ground-native")
require(len(land) == 137 and total(land,"triangles") == 428229 and total(land,"vertices") == 427523, "terrain")
for cell in land:
    require(sum(int(v) for k,v in cell.items() if k.startswith("slot_")) == int(cell["triangles"]), "material counts")
require(total(land,"vertices")*48 + total(land,"triangles")*6 == int(next(r["total_bytes"] for r in models if r["owner"]=="terrain")), "terrain bytes")
require(len(read("Harbor-LOD-comparison","history/startup")) == 1510, "building inventory")
frames = read("Harbor-final-frame-check")
require(len(frames) == 10 and max(int(r["maximum_delta"]) for r in frames) == 3, "direct draw comparison")
print("OK")
