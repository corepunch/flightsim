"""Fit the painted Pressure Lock wall sheet once per structural bay."""


def build_pressure_wall(rect, low, high, axis, box):
    left, far, right, near = rect
    start, end = (left, right) if axis == 0 else (far, near)
    bays = max(1, round((end - start) / 3.2))
    joints = [start + (end - start) * bay / bays for bay in range(bays)]
    for a, b in zip(joints, (*joints[1:], end)):
        bounds = (a, far, b, near) if axis == 0 else (left, a, right, b)
        box("pressureWall", bounds, low, high, fit=True)
