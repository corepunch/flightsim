"""Shared silhouette tolerance in fitted metres for wheels and wheel arches."""
import math


def arc_step(radius,distant):
    # Limit the gap between each straight chord and the true circle at
    # its midpoint. At distance the extra centimetre is below a pixel.
    error=.017 if distant else .0055
    return 2*math.acos(1-error/radius)


def segments(radius,distant):
    # Opposite flats give the tread a stable contact edge at rest.
    return 2*math.ceil(math.pi/arc_step(radius,distant))


def wheel_segments(radius):
    return dict(near=segments(radius,False),far=segments(radius,True))
