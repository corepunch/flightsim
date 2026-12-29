#!/usr/bin/env python3
"""Observe OS and native memory at completed direct-route checkpoints."""
import argparse
import csv
import json
import os
import select
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
MAP = "games/harbor-district/data/maps/smena"
DEFAULT_NATIVE = "build/CityRoute/native"
DEFAULT_OUTPUT = "build/CityRoute/MemoryRun"
OS_STEPS = {-3, -2, -1, 0, 1, 11, 131, -4, -5}
RAW_FIELDS = ("step frame phys high_water graphics compressed malloc malloc_reserved metal color depth shadow "
              "textures texture_count vertices indices geometry vertex_count index_count color_tables model_bytes heap_used heaps sky_indices uniforms "
              "meshes draws shadow_draws color_triangles shadow_triangles draw_list pipelines index_file").split()
FIELDS = RAW_FIELDS + ["mesh_metadata", "geometry_overhead", "heap_unused", "metal_residual"]


def fail(message):
    print(f"memory: {message}", file=sys.stderr)
    raise SystemExit(1)


def footprint(pid, destination):
    result = subprocess.run(["/usr/bin/footprint", "-p", str(pid), "-f", "bytes", "-w", "-j", str(destination)],
                            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=20)
    if result.returncode:
        fail(f"footprint failed ({result.returncode}): {result.stderr.strip()[-300:]}")
    try:
        data = json.loads(Path(destination).read_text())
        process = data["processes"][0]
        categories = {name: int(item["dirty"]) for name, item in process["categories"].items()}
        total = int(process["footprint"])
    except (OSError, ValueError, KeyError, IndexError, TypeError) as error:
        fail(f"cannot read footprint JSON {destination}: {error}")
    if process["pid"] != pid or data["bytes per unit"] != 1:
        fail("unexpected footprint process or units")
    return {"footprint": total, "categories": categories, "unclassified": total - sum(categories.values())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", default=DEFAULT_NATIVE)
    parser.add_argument("--output", default=DEFAULT_OUTPUT)
    args = parser.parse_args()
    result = measure(Path(args.native), Path(args.output), os.environ.copy())
    best = result["peak"]
    print(f"Peak at frame {best['frame']}, footprint {best['phys']/1e6:.2f} MB, "
          f"Metal {best['metal']/1e6:.2f} MB, live malloc {best['malloc']/1e6:.2f} MB")


def measure(native, output, env):
    if not native.is_absolute():
        native = ROOT / native
    if not output.is_absolute():
        output = ROOT / output
    if not native.is_file():
        fail(f"missing executable {native}")
    output.mkdir(parents=True, exist_ok=True)
    env = env.copy()
    env.update(HARBOR_FIXED_HOUR="12", HARBOR_FIXED_WEATHER="clear", CITY_VIEW_METRES="525")
    command = [str(native), MAP, str(output.relative_to(ROOT) if output.is_relative_to(ROOT) else output), "--memory", "--observe"]
    rows = []
    os_rows = {}
    best = None
    max_frame_phys = -1
    with tempfile.TemporaryFile(mode="w+") as errors:
        child = subprocess.Popen(command, cwd=ROOT, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=errors, text=True, bufsize=1)

        try:
            while True:
                # The child emits exactly one line before it waits for an ACK.
                if not select.select([child.stdout], [], [], 45)[0]:
                    fail("native observer made no progress")
                value = child.stdout.readline()
                if not value:
                    break
                try:
                    tokens = dict(part.split("=", 1) for part in value.split())
                    row = {field: int(tokens[field]) for field in RAW_FIELDS}
                except (ValueError, KeyError) as error:
                    fail(f"invalid native memory row {value[:240]!r}: {error}")
                step = row["step"]
                take_os = step in OS_STEPS
                if step >= 0 and row["phys"] > max_frame_phys:
                    max_frame_phys = row["phys"]
                    take_os = True
                    best = row
                # Heap accounting is decomposed into live geometry, allocator
                # slack inside heaps, and unoccupied heap capacity. The Metal
                # residual is separate and may be negative if API estimates
                # overlap or vary asynchronously.
                row["mesh_metadata"] = row["geometry"] - row["vertices"] - row["indices"] - row["color_tables"]
                row["geometry_overhead"] = row["heap_used"] - row["geometry"]
                row["heap_unused"] = row["heaps"] - row["heap_used"]
                tracked = (row["geometry"] + row["geometry_overhead"] + row["heap_unused"] + row["textures"] +
                           row["color"] + row["depth"] + row["shadow"] + row["uniforms"] + row["sky_indices"])
                row["metal_residual"] = row["metal"] - tracked
                rows.append(row)
                if take_os:
                    with tempfile.NamedTemporaryFile(prefix="city-footprint-", suffix=".json", delete=False) as file:
                        snapshot = Path(file.name)
                    try:
                        os_rows[str(step)] = footprint(child.pid, snapshot)
                    finally:
                        snapshot.unlink(missing_ok=True)
                child.stdin.write("\n")
                child.stdin.flush()
            child.stdin.close()
            code = child.wait(timeout=30)
            if code:
                errors.seek(0)
                fail(f"native exited {code}: {errors.read()[-500:]}")
            if [r["step"] for r in rows] != [*range(-3, 132), -4, -5]:
                fail("incomplete startup, warmup, motion or teardown")
            if [r["frame"] for r in rows if r["step"] >= 0] != [0]*12 + list(range(1, 121)):
                fail("inconsistent camera sequence")
            if any(min(r["mesh_metadata"], r["geometry_overhead"], r["heap_unused"]) < 0 or
                   not 2*r["index_count"] <= r["indices"] <= 4*r["index_count"] for r in rows):
                fail("inconsistent geometry ledger")
            if not best or not best["vertex_count"] or not best["draws"] or not best["shadow_draws"]:
                fail("missing rendered city measurements")
        except BaseException:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait(timeout=5)
            raise

    payload = {"peak": best, "frames": rows, "os": os_rows}
    (output / "memory.json").write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n")
    with (output / "memory.csv").open("w", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    return payload


if __name__ == "__main__":
    main()
