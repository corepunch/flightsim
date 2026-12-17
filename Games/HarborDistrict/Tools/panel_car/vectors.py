import math


def add(a, b):
    return tuple(x+y for x, y in zip(a, b))


def sub(a, b):
    return tuple(x-y for x, y in zip(a, b))


def scale(a, k):
    return tuple(x*k for x in a)


def unit(p):
    return scale(p, 1/math.sqrt(sum(x*x for x in p)))


def lerp(a, b, t):
    return add(a, scale(sub(b, a), t))


def cross(a, b):
    x, y, z = a
    u, v, w = b
    return (y*w-z*v, z*u-x*w, x*v-y*u)


def dot(a, b):
    return sum(x*y for x,y in zip(a,b))


def clamp(t):
    return max(0, min(1, t))


def along(origin,target,run):
    return add(origin,scale(unit(sub(target,origin)),run))
