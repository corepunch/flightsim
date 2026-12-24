"""Estimate distance-clock metadata from an existing, complete sampled gait.

Nothing here edits a pose, fits a body, or creates an animation. Supply the
actual source skin evaluated on its original loop, its bind shape, and
explicit foot influence membership. Inputs are metres, Y up, +Z forward.
The same physical estimator applies to any skeleton/character. Archive the
source header distance separately from the visible planted-foot fit.
"""
from __future__ import annotations

import math
import numpy as np


def _circular_runs(mask: np.ndarray) -> list[np.ndarray]:
    """All contiguous true intervals on a periodic clip."""
    n = len(mask)
    if not mask.any() or mask.all():
        raise ValueError("A gait needs both a planted interval and swing")
    starts = np.flatnonzero(mask & ~np.roll(mask, 1))
    runs = []
    for first in starts:
        indices = []
        i = int(first)
        while mask[i]:
            indices.append(i)
            i = (i + 1) % n
        runs.append(indices)
    return [np.asarray(run, dtype=int) for run in runs]


def _low_bind_indices(bind: np.ndarray, member: np.ndarray) -> np.ndarray:
    """A sole patch, not an arbitrary toe/ankle joint or UV-chart count."""
    ids = np.flatnonzero(member > .5)
    if len(ids) < 3:
        raise ValueError("Foot must have actual majority-influenced skin points")
    heights = bind[ids, 1]
    ids = ids[heights <= heights.min() + .15 * np.ptp(heights) + 1e-8]
    # Original split UV vertices must not overweight a physical point.
    _, representatives = np.unique(np.round(bind[ids], 6), axis=0, return_index=True)
    ids = ids[np.sort(representatives)]
    if len(ids) < 2:
        raise ValueError("Need a real sole patch, not one support marker")
    return ids


def _support_area(points: np.ndarray, tolerance: float) -> float:
    """Horizontal convex support patch; a heel/toe line has strip area."""
    points = sorted(map(tuple, np.unique(points, axis=0)))
    if not points:
        raise ValueError("Empty foot support patch")

    def cross(o, a, b):
        return (a[0]-o[0])*(b[1]-o[1])-(a[1]-o[1])*(b[0]-o[0])

    lower, upper = [], []
    for q in points:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], q) <= 0:
            lower.pop()
        lower.append(q)
    for q in reversed(points):
        while len(upper) >= 2 and cross(upper[-2], upper[-1], q) <= 0:
            upper.pop()
        upper.append(q)
    hull = np.asarray(lower[:-1]+upper[:-1])
    area = 0.
    if len(hull) >= 3:
        area = abs(np.sum(hull[:, 0]*np.roll(hull[:, 1], -1) -
                          hull[:, 1]*np.roll(hull[:, 0], -1)))*.5
    # Ground contact has a finite physical tolerance. At toe-off, a line
    # or point supports less area than the flat planted sole.
    length = max((np.linalg.norm(np.asarray(a)-b) for a in points for b in points),
                 default=0.)
    return max(area, length*tolerance, tolerance*tolerance)


def estimate_stance(bind, poses, feet, *, fps: float, height: float,
                    authored_distance: float, multi_stride: bool = False) -> dict:
    """Return contact phases and the equal-left/right stance distance fit.

    `bind`: V×3 actual skin positions in normalized source metres.
    `poses`: N×V×3 complete original cyclic skin key positions.
    `feet`: (left, right) arrays of each vertex's summed foot/toe influence.
    `height`: physical reference height in metres; used for the same
    proportional 3.5%-height support band for both sexes and body sizes.
    `authored_distance`: original source's measured/header metres per clip.

    A planted interval must have a low sole in both adjacent frames and travel
    backwards in the in-place clip. Measure velocities only at support
    points low in both adjacent frames. Weight by their actual horizontal
    support area, so rolling onto the toe or heel does not dominate the
    flat planted sole. Give equal weight to the two actual stance intervals.
    The original track and its frame timing are untouched. This only converts
    the game's measured world displacement to an authored gait sample phase.
    """
    bind = np.asarray(bind, dtype=float)
    poses = np.asarray(poses, dtype=float)
    feet = np.asarray(feet, dtype=float)
    if (bind.ndim != 2 or bind.shape[1] != 3 or poses.ndim != 3 or
            poses.shape[1:] != bind.shape or len(poses) < 6 or
            feet.shape != (2, len(bind)) or not np.isfinite(bind).all() or
            not np.isfinite(poses).all() or not np.isfinite(feet).all() or
            feet.min() < 0 or feet.max() > 1+1e-6 or
            np.any(feet.sum(axis=0) > 1+1e-6) or
            not math.isfinite(fps) or not 1 <= fps <= 240 or
            not math.isfinite(height) or height <= 0 or
            not math.isfinite(authored_distance) or authored_distance <= 0):
        raise ValueError("Invalid actual cyclic skin inputs")

    duration = len(poses)/fps
    header_speed = authored_distance/duration
    support = height*.035
    point_band = height*.008
    minimum_backward_speed = height*.15
    sides = []
    phase_starts = []
    for member in feet:
        ids = _low_bind_indices(bind, member)
        sole = poses[:, ids, :]
        low = sole[:, :, 1].min(axis=1)
        relative = sole[:, :, 1] - low[:, None]
        common = ((relative <= point_band) &
                  (np.roll(relative, -1, axis=0) <= point_band))
        vertex_backwards = (sole[:, :, 2] -
                            np.roll(sole[:, :, 2], -1, axis=0))*fps
        backwards = np.sum(vertex_backwards*common, axis=1)/np.maximum(1, common.sum(axis=1))
        level = low.min() + support
        planted = ((low <= level) & (np.roll(low, -1) <= level) &
                   (backwards >= minimum_backward_speed) & common.any(axis=1))
        runs = _circular_runs(planted)
        # One-sample contacts have no sustained support. A multi-stride
        # clip measures all real alternating intervals rather than forcing
        # the source to one cycle or inventing equally spaced footfalls.
        intervals = [run for run in runs if len(run) >= 2]
        if not intervals:
            raise ValueError("No reliable two-sample planted interval")
        if not multi_stride:
            intervals = [max(intervals, key=lambda x: (len(x), -x[0]))]
        phase_starts.append([int(run[0]) for run in intervals])
        interval = np.concatenate(intervals)
        speeds = backwards[interval]
        weights = np.asarray([_support_area(sole[i][common[i]][:, (0, 2)], point_band)
                              for i in interval])
        sides.append((interval, speeds, weights, len(ids), float(low.min())))

    # Least squares over each true stance, weighted by measured support area,
    # then equal physical left/right weighting. No per-rig speed constant.
    fitted_speed = float(np.mean([np.average(speeds, weights=weights)
                                  for _, speeds, weights, _, _ in sides]))
    if not (minimum_backward_speed < fitted_speed < 20):
        raise ValueError("Invalid stance-derived speed")

    def rms(speed):
        return math.sqrt(float(np.mean([np.average((v-speed)**2, weights=w)
                                       for _, v, w, _, _ in sides])))

    strides = len(phase_starts[0])
    if len(phase_starts[1]) != strides:
        raise ValueError("Left/right stance counts must match")
    events = sorted((i, side) for side, starts in enumerate(phase_starts) for i in starts)
    if any(events[i][0] == events[i-1][0] or events[i][1] == events[i-1][1]
           for i in range(len(events))):
        raise ValueError("Stance contacts must alternate")
    contacts = [float(i/len(poses)) for i, _ in events]
    result = {
        "distanceMetresPerCycle": fitted_speed*duration,
        "stridesPerClip": strides,
        "stancePhase": min(phase_starts[0])/len(poses),
        "contactPhases": contacts,
        "authoredDistanceMetresPerClip": authored_distance,
        "authoredMetresPerSecond": header_speed,
        "stanceFitMetresPerSecond": fitted_speed,
        "authoredStanceSlipRmsMps": rms(header_speed),
        "fittedStanceSlipRmsMps": rms(fitted_speed),
        "supportBandMetres": support,
        "supportPointBandMetres": point_band,
        "feet": [
            {"side": name, "indices": indices.tolist(), "solePoints": count,
             "minimumSoleYMetres": floor, "meanBackwardMps": float(speeds.mean()),
             "medianBackwardMps": float(np.median(speeds)),
             "supportAreaWeightedMps": float(np.average(speeds, weights=weights))}
            for name, (indices, speeds, weights, count, floor) in zip(("left", "right"), sides)
        ],
    }
    return result
