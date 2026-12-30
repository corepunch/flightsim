"""Validate a locally supplied PS3 ANT bank, EA BIG archive or ISO in place."""
from __future__ import annotations

import argparse
from collections import Counter
import math
from pathlib import Path

from source import banks
from stream import checked_times, marker_tracks, raw_keys, records
from tracks import constant_rotations, dct_ticks, vbr


def state_flow(controller, objects):
    """Project ordered edges, entry tests and windows onto external Boolean inputs.

    This exercises routing, not EA's game-specific signal evaluation. The two
    directions of a window have independent inputs even if they share an ID.
    """
    ids = controller.refs("StateFlowNodeAssets")
    index = {key: i for i, key in enumerate(ids)}
    edges = controller.refs("StateFlowTransitionAssets")
    if len(index) != len(ids) or controller.scalar("StartNode") not in index:
        raise ValueError("invalid state membership or initial node")
    graph, used = [], set()
    for key in ids:
        node = objects.get(key)
        if node is None or node.kind != "StateFlowNodeControllerAsset":
            raise ValueError("missing state")
        if node.refs("EnumTrueConditions") or node.refs("EnumFalseConditions"):
            raise ValueError("unsupported enumeration gate")
        outgoing = []
        for guid in node.refs("Transitions"):
            edge = objects.get(guid)
            if (edge is None or edge.kind != "StateFlowTransitionAsset" or guid in used or
                    edge.scalar("From") != key or edge.scalar("To") not in index):
                raise ValueError("invalid transition endpoints or owner")
            used.add(guid)
            target = edge.scalar("To")
            destination = objects.get(target)
            if destination is None:
                raise ValueError("missing destination")
            yes = set(edge.refs("ConditionsRequiredTrue") + destination.refs("EntryConditionsRequiredTrue"))
            no = set(edge.refs("ConditionsRequiredFalse") + destination.refs("EntryConditionsRequiredFalse"))
            for window in ("BranchWindowTypeAsset", "BranchInWindowTypeAsset"):
                value = edge.scalar(window)
                if value != bytes(16):
                    yes.add((window, value))
            outgoing.append((index[target], yes, no))
        graph.append((bool(node.scalar("IsConduit")), outgoing))
    if len(edges) != len(used) or set(edges) != used:
        raise ValueError("inconsistent transition directory")
    return graph


class Links:
    """Keep only IDs, never the objects in earlier banks."""
    def __init__(self):
        self.layouts, self.subjects = set(), set()
        self.clip_targets, self.sync_targets = Counter(), Counter()

    def track(self, objects):
        for guid, record in objects.items():
            if record.kind == "LayoutHierarchyAsset":
                self.layouts.add(guid)
            if record.kind in ("SequenceContainerAsset", "ClipControllerAsset"):
                self.subjects.add(guid)
            if record.kind == "ClipControllerAsset":
                self.clip_targets[record.scalar("Target")] += 1
            if record.kind == "SyncPointControllerAsset":
                self.sync_targets[record.scalar("SubjectControllerAsset")] += 1

    def unresolved(self):
        return {
            "unresolved clip targets": sum(n for k, n in self.clip_targets.items() if k not in self.layouts),
            "unresolved sync targets": sum(n for k, n in self.sync_targets.items() if k not in self.subjects),
        }


def inspect_bank(data, native=None, links=None, validation=None):
    counts = Counter(banks=1, expanded_bytes=len(data))
    objects = {}
    for record in records(data):
        if record.guid in objects:
            raise ValueError("duplicate object identifier")
        objects[record.guid] = record
    if not objects:
        raise ValueError("empty object directory")
    if links is not None:
        links.track(objects)
    if validation:
        validation.index(objects)
    counts["objects"] = len(objects)
    codecs = {"VbrAnimationAsset": b"VBR ", "Vbr2AnimationAsset": b"VBR2",
              "DctAnimationAsset": b"DCT ", "RawAnimationAsset": b"RAW "}
    for record in objects.values():
        kind = record.kind
        if kind in codecs:
            counts[kind] += 1
            base = record.base()
            if base.scalar("CodecType").to_bytes(4, "big") != codecs[kind] or not math.isfinite(base.scalar("TrimOffset")):
                raise ValueError("inconsistent animation metadata")
            if kind.startswith("Vbr"):
                layout = vbr(record)
                end = layout.ticks[-1]
                counts["VBR blocks"] += len(layout.blocks)
                counts["VBR key times"] += len(layout.ticks)
                counts["VBR implicit timelines"] += isinstance(layout.ticks, range)
                counts["VBR constant quaternions"] += sum(1 for _ in constant_rotations(record, layout))
            elif kind == "DctAnimationAsset":
                ticks = dct_ticks(record)
                end = ticks[-1]
                counts["DCT key times"] += len(ticks)
            else:
                counts["raw keys"] += sum(1 for _ in raw_keys(record))
                end = record.values("KeyTimes", 4)[-1]
            if end != base.scalar("EndFrame"):
                raise ValueError("timeline does not reach animation endpoint")
        elif kind == "ClipControllerAsset":
            animation = objects.get(record.scalar("Anim"))
            if animation is None or animation.kind not in codecs:
                raise ValueError("missing or unsupported animation")
            for field in ("NumTicks", "FPS", "FPSScale"):
                value = record.scalar(field)
                if not math.isfinite(value) or value <= 0:
                    raise ValueError("invalid clip timing")
            counts["clips"] += 1
            counts["clip targets outside bank"] += record.scalar("Target") not in objects
        elif kind == "BoneSeqMarkersTag":
            counts["marker tags"] += 1
            for _, _, times, _, _ in marker_tracks(record):
                counts["marker tracks"] += 1
                counts["marker samples"] += len(times)
        elif kind == "SyncPointControllerAsset":
            points = checked_times(record.values("SyncPointTimes", 8), 1)
            counts["sync tracks"] += 1
            counts["coincident sync tracks"] += len(set(points)) != len(points)
            if native:
                native.check_sync(points)
                counts["native sync tracks"] += 1
        elif kind == "SkeletonAsset":
            counts["skeletons"] += 1
            counts["joints"] += sum(1 for _ in record.joints())
        elif kind == "RigAsset":
            skeleton = objects.get(record.scalar("Skeleton"))
            if skeleton is None or skeleton.kind != "SkeletonAsset":
                raise ValueError("missing skeleton")
            counts["rigs"] += 1
        elif kind == "StateFlowControllerAsset":
            graph = state_flow(record, objects)
            counts["state flows"] += 1
            counts["nodes"] += len(graph)
            counts["transitions"] += sum(len(out) for _, out in graph)
            if native:
                cases = native.check_flow(graph)
                counts["native routing checks"] += cases
                if "locomotion" in record.name.casefold():
                    counts["native locomotion routing checks"] += cases
        elif kind == "LayersControllerAsset":
            layers = record.refs("ControllerAssets")
            if (any(guid not in objects for guid in layers) or
                    len(record.refs("BlendMaskControllers")) != len(layers) or
                    any(len(record.values(k, 7)) != len(layers) for k in ("UpdateRates", "UpdateModes", "BlendModes"))):
                raise ValueError("inconsistent layer directory")
            counts["layer stacks"] += 1
            counts["layers"] += len(layers)
        elif kind == "BlendMaskAsset":
            mask = record.values("Values", 8)
            if not all(0 <= value <= 1 for value in mask):
                raise ValueError("out-of-range blend mask")
            if native:
                native.check_mask(mask)
                counts["native mask weights"] += len(mask)
            counts["blend masks"] += 1
            counts["mask weights"] += len(mask)
    return counts


def audit(source, native=None, validation=None, visit=None):
    totals, links = Counter(), Links()
    for name, data in banks(source):
        try:
            counts = inspect_bank(data, native, links, validation)
        except ValueError as exc:
            raise ValueError(f"{name} — {exc}") from exc
        if visit:
            visit(name, counts)
        totals.update(counts)
    if validation:
        for name, data in banks(source):
            try:
                validation.decode(data)
            except ValueError as exc:
                raise ValueError(f"{name} — {exc}") from exc
        totals.update(validation.report())
    totals.update(links.unresolved())
    return totals


def _list(name, counts):
    print(f"{name}  {counts['objects']} objects  {counts['clips']} clips  "
          f"{counts['state flows']} state flows  {counts['marker tracks']} marker tracks")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--native", action="store_true", help="compare routes, masks and sync points to the shared C runtime")
    parser.add_argument("--decode", action="store_true", help="decode numbered channels and check marker poses in a second pass")
    parser.add_argument("--list", action="store_true", help="include per-bank counts")
    args = parser.parse_args()
    native = validation = None
    if args.native:
        from native import Native
        native = Native()
    if args.decode:
        from validate import Validation
        validation = Validation()
    try:
        totals = audit(args.source, native, validation, _list if args.list else None)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    for label in sorted(totals, key=str.casefold):
        print(f"{label:<35} {totals[label]:>11,}")


if __name__ == "__main__":
    main()
