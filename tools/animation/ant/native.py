"""Opt-in local comparison of projected CBA graphs with the shared C evaluator."""
from __future__ import annotations

import ctypes as c
from itertools import product
from pathlib import Path
import subprocess
import tempfile


class _Node(c.Structure):
    _fields_ = [("first", c.c_uint16), ("count", c.c_uint8), ("conduit", c.c_bool)]


class _Edge(c.Structure):
    _fields_ = [("required", c.c_uint32), ("blocked", c.c_uint32), ("target", c.c_uint8)]


class _Flow(c.Structure):
    _fields_ = [("nodes", c.POINTER(_Node)), ("edges", c.POINTER(_Edge)),
                ("edge_count", c.c_uint16), ("node_count", c.c_uint8)]


def _reachable(graph, start):
    """Only edges from this state and the conduits it can enter run this tick."""
    active, pending = set(), [start]
    while pending:
        index = pending.pop()
        if index in active:
            continue
        active.add(index)
        pending.extend(dst for dst, _, _ in graph[index][1] if graph[dst][0])
    return active


def _reference(graph, current, on, path=()):
    if current in path:
        return None
    for target, required, blocked in graph[current][1]:
        if required <= on and not blocked & on:
            if not graph[target][0]:
                return target
            result = _reference(graph, target, on, path + (current,))
            if result is not None:
                return result
    return None


def _cases(keys, routes):
    if len(keys) <= 17:
        for combination in product((False, True), repeat=len(keys)):
            yield {k for k, enabled in zip(keys, combination) if enabled}
    else:
        # Keep the optional check bounded on large non-locomotion graphs.
        yield set()
        yield set(keys)
        for _, required, blocked in routes:
            yield required
            yield set(keys) - blocked
            for key in required | blocked:
                yield required ^ {key}


class Native:
    def __init__(self):
        source = Path(__file__).resolve().parents[3] / "plugins/locomotion/client/Flow.m"
        with tempfile.TemporaryDirectory() as work:
            lib = Path(work) / "flow.dylib"
            subprocess.run(["clang", "-std=c17", "-x", "c", "-O2", "-dynamiclib",
                            str(source), "-o", str(lib)], check=True)
            self.lib = c.CDLL(str(lib))
        self.select = self.lib.LocomotionFlowSelect
        self.select.argtypes = [c.POINTER(_Flow), c.c_uint8, c.c_uint32]
        self.select.restype = c.c_uint8
        self.sync = self.lib.LocomotionSyncPhase
        self.sync.argtypes = [c.c_float, c.POINTER(c.c_float), c.POINTER(c.c_float), c.c_uint8]
        self.sync.restype = c.c_float
        self.blend = self.lib.LocomotionBlendLayer
        self.blend.argtypes = [c.POINTER(c.c_float)] * 3 + [c.c_uint16, c.c_float, c.c_int]
        self.blend.restype = None

    def check_mask(self, weights):
        if not 0 < len(weights) <= 65535:
            raise ValueError("invalid native blend mask size")
        array = c.c_float * len(weights)
        mask, layer = array(*weights), array(*([.375] * len(weights)))
        for additive in (False, True):
            pose = array(*([.125] * len(weights)))
            self.blend(pose, layer, mask, len(weights), .75, additive)
            for value, weight in zip(pose, weights):
                expected = .125 + (.375 if additive else .25) * weight * .75
                if not abs(value - expected) < 1e-6:
                    raise ValueError("native mask response mismatch")

    def check_flow(self, graph):
        if len(graph) > 64:
            raise ValueError("graph exceeds native node budget")
        cases = 0
        for start, (conduit, _) in enumerate(graph):
            if conduit:
                continue
            active = _reachable(graph, start)
            nodes = (_Node * len(graph))()
            routes = []
            for index in sorted(active):
                via, outgoing = graph[index]
                if len(outgoing) > 255:
                    raise ValueError("node exceeds native edge budget")
                nodes[index] = _Node(len(routes), len(outgoing), via)
                routes.extend(outgoing)
            keys = {k for _, yes, no in routes for k in yes | no}
            if len(keys) > 32:
                raise ValueError("route exceeds native signal budget")
            bits = {k: 1 << i for i, k in enumerate(keys)}

            def mask(on):
                return sum(bits[k] for k in on)

            edges = (_Edge * len(routes))(*(_Edge(mask(y), mask(n), dst) for dst, y, n in routes))
            flow = _Flow(nodes, edges, len(edges), len(nodes))
            for on in _cases(keys, routes):
                expected = _reference(graph, start, on)
                actual = self.select(c.byref(flow), start, mask(on))
                if actual != (start if expected is None else expected):
                    raise ValueError("native routing disagrees with reference traversal")
                cases += 1
        return cases

    def check_sync(self, markers):
        n = len(markers)
        if not 2 <= n <= 255:
            raise ValueError("invalid native sync track size")
        array = c.c_float * n
        even = array(*(i / (n - 1) for i in range(n)))
        track = array(*markers)
        # Compare both directions. Repeated source markers skip to the last.
        for src, dst in ((even, track), (track, even)):
            for i, phase in enumerate(src):
                if i and i + 1 < n and phase == src[i + 1]:
                    continue
                actual = self.sync(phase, src, dst, n)
                if not abs(actual - dst[i]) < 1e-5:
                    raise ValueError("native sync missed marker")
                if i and phase > src[i - 1]:
                    half = self.sync(.5 * (phase + src[i - 1]), src, dst, n)
                    if not abs(half - .5 * (dst[i] + dst[i - 1])) < 1e-5:
                        raise ValueError("native sync missed interval midpoint")
