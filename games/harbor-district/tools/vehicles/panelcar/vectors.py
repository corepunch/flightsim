import math


def add(a, b):
    return tuple(x+y for x, y in zip(a, b))


def sub(a, b):
    return tuple(x-y for x, y in zip(a, b))


def scale(a, k):
    return tuple(x*k for x in a)


def _ordered_sum(values):
    # Diagonal selection on nearly planar quads depends on the original
    # reduction order. Python 3.12 changed how sum accumulates floats.
    result = 0.0
    for value in values:
        result += value
    return result


def unit(p):
    return scale(p, 1/math.sqrt(_ordered_sum(x*x for x in p)))


def lerp(a, b, t):
    return add(a, scale(sub(b, a), t))


def cross(a, b):
    x, y, z = a
    u, v, w = b
    return (y*w-z*v, z*u-x*w, x*v-y*u)


def dot(a, b):
    return _ordered_sum(x*y for x,y in zip(a,b))


def clamp(t):
    return max(0, min(1, t))


def along(origin,target,run):
    return add(origin,scale(unit(sub(target,origin)),run))
