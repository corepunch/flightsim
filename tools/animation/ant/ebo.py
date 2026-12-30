"""Offline NBA Live 08 body motion from the supplied PS3 ANT v23 banks."""
from bisect import bisect_right
import math
import struct

from nba import _catalog, _member
from pose import Hierarchy, unit


class Bank:
    """EBO metadata is little endian. Absolute pointers in the PS3 body are big endian."""
    def __init__(self, path, bank):
        self.data = _member(path, bank + ".ebo")
        _, _, self.assets = _catalog(self.data)
        self.end = struct.unpack_from("<I", self.data, 8)[0]

    def check(self, offset, length):
        if offset < 128 or length < 0 or offset + length > self.end:
            raise ValueError("EBO data outside object body")

    def read(self, offset, fmt):
        self.check(offset, struct.calcsize(">" + fmt))
        return struct.unpack_from(">" + fmt, self.data, offset)

    def string(self, offset):
        self.check(offset, 1)
        end = self.data.find(b"\0", offset, min(self.end, offset + 128))
        if end <= offset:
            raise ValueError("invalid rig name")
        return self.data[offset:end].decode("ascii")


class PlayerRig(Hierarchy):
    """Resolve the NBAPlayer skeleton, SQT defaults and AnimRig float offsets."""
    def __init__(self, common):
        player = common.assets["NBAPlayer"]
        dofs, rigs, skeleton, pose = common.read(player + 28, "4I")
        total, groups, size = common.read(player + 72, "3I")
        if not (1 <= groups <= 256 and 1 <= total <= 4096 and common.read(pose, "I") == (size,)):
            raise ValueError("invalid player rig")
        common.check(pose, size)
        count, _, parents, names, maps = common.read(skeleton + 4, "HHIII")
        if not 1 <= count <= 512:
            raise ValueError("invalid joint count")
        start, = common.read(pose + 12, "I")
        if start + 48*count > size:
            raise ValueError("truncated default pose")
        order = []
        self.parents = {}
        self.defaults = {}
        for i, (ptr, parent) in enumerate(zip(common.read(names, f"{count}I"),
                                               common.read(parents, f"{count}H"))):
            name = common.string(ptr)
            if name in self.parents or (parent >= i if i else parent != 0xffff):
                raise ValueError("invalid EBO joint hierarchy")
            order.append(name)
            self.parents[name] = order[parent] if i else None
            scale = start + i*48
            translation, rotation = scale + 16, scale + 32
            flags, *offsets = common.read(maps + i*36 + 4, "4I")
            if flags > 7 or any(ptr != (address if flags & bit else 0)
                                for ptr, address, bit in zip(offsets, (scale, rotation, translation), (1, 2, 4))):
                raise ValueError("inconsistent SQT map")
            # Matrix decomposition in this bank leaves unit scales within two float32 ULPs.
            if not all(abs(v-1) <= 2**-22 for v in common.read(pose + scale, "3f")):
                raise ValueError("scaled EBO skeleton")
            self.defaults[name + ".s"] = (1., 1., 1.)
            self.defaults[name + ".q"] = unit(common.read(pose + rotation, "4f"))
            self.defaults[name + ".t"] = common.read(pose + translation, "3f")
            if not all(map(math.isfinite, self.defaults[name + ".t"])):
                raise ValueError("nonfinite joint offset")

        for group in range(rigs, rigs + groups*60, 60):
            if common.string(common.read(group + 24, "I")[0]) == "AnimRig":
                break
        else:
            raise ValueError("missing animation rig")
        first, _, self.signature, used = common.read(group + 36, "IIIH")
        if first != dofs or not 1 <= used <= total:
            raise ValueError("invalid animation rig channels")
        self.channels = {}
        self.slots = {}
        for row in range(first, first + used*32, 32):
            name = common.string(common.read(row + 4, "I")[0])
            offset, joint = common.read(row + 16, "IH")
            quat = name.endswith(".q") or name == "deltaQ"
            width = 3 if name.endswith((".t", ".s")) or name == "deltaT" else 1
            if (name in self.channels or offset % 4 or offset + (16 if quat else 4*width) > size
                    or (name.endswith((".q", ".t", ".s")) and
                        (joint >= count or name[:-2] != order[joint]))):
                raise ValueError("invalid animation rig binding")
            slot = offset // 4
            self.channels[name] = tuple(range(slot, slot + width))
            for key in self.channels[name]:
                if key in self.slots:
                    raise ValueError("overlapping rig channels")
                self.slots[key] = quat


def _components(x, y, z, bits):
    # The low third of each word supplies W, most significant group first.
    mask = (1 << bits) - 1
    w = ((x & mask) << (bits*2)) | ((y & mask) << bits) | (z & mask)
    return x >> bits, y >> bits, z >> bits, w


def _absolute(data, offset):
    values = _components(*struct.unpack_from(">3H", data, offset), 4)
    if max(values) > 4094:
        raise ValueError("invalid absolute quaternion code")
    return unit(tuple((v-2047)/2047 for v in values))


def _delta(q, codes, low, step):
    # The differential predictor carries the lower edge of the quantization
    # cell. Estimate the displayed rotation at its centre only once, without
    # feeding the half-step into the next prediction.
    value = tuple(x + low + step*v for x, v in zip(q, _components(*codes, 2)))
    return unit(value), unit(tuple(x + step*.5 for x in value))


def _mix(a, b, weight):
    if len(a) == 4:
        sign = -1 if sum(x*y for x, y in zip(a, b)) < 0 else 1
        q = tuple(x + weight*(y*sign-x) for x, y in zip(a, b))
        length = math.hypot(*q)
        return tuple(v/length for v in q)
    return tuple(x + weight*(y-x) for x, y in zip(a, b))


PLANT_CURVES = tuple(side + part + field for side in ("Left", "Right")
                     for part in ("Foot", "ToeBase") for field in (".height", ".vel"))


def operator_stack(common, rig):
    """Resolve the NBAPlayer stack in file order. Slots may hold non-channel tokens."""
    player = common.assets["NBAPlayer"]
    dofs, groups, _, _, stack = common.read(player+28, "5I")
    total, count = common.read(player+72, "II")
    table, length, bindings = common.read(stack+24, "3I")
    if table != groups or not 1 <= length <= 256:
        raise ValueError("invalid player operator stack")
    matrices = {}
    joints = tuple(rig.parents)
    for group in range(groups, groups+60*count, 60):
        name = common.string(common.read(group+24, "I")[0])
        if name in ("LocalMatrix", "GlobalMatrix"):
            first, = common.read(group+36, "I")
            index, remainder = divmod(first-dofs, 32)
            if remainder or not 0 <= index < total:
                raise ValueError("invalid matrix group")
            matrices[index] = name

    def label(slot, offset):
        if slot >= total:
            return "-" if slot == 0xffff else f"#{slot}"
        if slot in matrices:
            joint, remainder = divmod(offset, 64)
            if remainder or joint >= len(joints):
                raise ValueError("invalid operator matrix binding")
            return matrices[slot] + ("." + joints[joint] if offset else "")
        name = common.string(common.read(dofs+slot*32+4, "I")[0])
        return name + (f"+{offset}" if offset else "")

    for b in common.read(bindings, f"{length}I"):
        ptr, asset, width, slots, offsets = common.read(b+20, "IIH2xII")
        if not 1 <= width <= 256:
            raise ValueError("invalid operator binding width")
        name = common.string(ptr)
        indices = common.read(slots, f"{width}I")
        offsets = common.read(offsets, f"{width}I")
        yield name, asset, tuple(map(label, indices, offsets))


def plant_settings(common):
    """Check the paired operator records. Their parameter names are not stored."""
    def pair(stage, width):
        keys = [common.assets[f"Footplant{stage}_{s}"] for s in ("Left", "Right")]
        a, b = [common.read(k+32, f"{width}f") for k in keys]
        if a != b or not all(math.isfinite(x) and x > 0 for x in a):
            raise ValueError(f"unrecognized foot plant {stage} settings")
        return a

    pre, post = pair("pre", 4), pair("post", 1)
    return pre, post


class PlantCurves:
    """Calibrate source-space signals once. Keep the runtime format title-independent."""
    def __init__(self, settings, reference, leg):
        # The first three pre-IK values track the two low-height plateaus
        # and a velocity gate. This is an interpretation, not a field schema.
        (ankle, toe, speed, _), _ = settings
        self.rest = [reference[side+part][0][1] for side in ("Left", "Right") for part in ("Foot", "ToeBase")]
        if not math.isfinite(leg) or leg <= 0:
            raise ValueError("invalid source leg length")
        self.leg = leg
        self.limits = ((ankle - .5*(self.rest[0]+self.rest[2]))/leg,
                       (toe - .5*(self.rest[1]+self.rest[3]))/leg, speed/leg)
        if not all(0 < x < 1 for x in self.limits):
            raise ValueError("unrecognized foot plant calibration")

    def header(self, fps):
        foot, toe, speed = self.limits
        return struct.pack("<3f", foot, toe, speed*fps)

    def pack(self, samples, fps):
        # Velocities follow the displacement to the next source sample.
        # Quantization can put a stationary marker just below zero.
        values = []
        for i, y in enumerate(self.rest):
            h, v = samples[PLANT_CURVES[2*i]], samples[PLANT_CURVES[2*i+1]]
            if not math.isfinite(h) or not math.isfinite(v):
                raise ValueError("nonfinite contact curve")
            height = round((h-y)*8192/self.leg)
            speed = round(max(0., v)*fps*1024/self.leg)
            if not -32768 <= height <= 32767 or not 0 <= speed <= 65535:
                raise ValueError("unsupported contact range")
            values.extend((height, speed))
        return struct.pack("<hHhHhHhH", *values)


class Clip:
    """An absolute SkelAnim. Only two bracketing sparse poses are needed for playback."""
    def __init__(self, bank, rig, name, *, joints=None, extra=()):
        self.name = name
        self.data = bank.data
        self.keys = rig.channels if joints is None else {
            k: v for k, v in rig.channels.items() if k in extra or (k.endswith((".q", ".t")) and k[:-2] in joints)}
        controller = bank.assets[name]
        skel, duration, fps, scale = bank.read(controller + 56, "Ifff")
        if (skel != controller + 84 or bank.read(skel+12, "4sI") != (b"SKEL", rig.signature)
                or not duration.is_integer() or not 1 <= duration <= 3600 or not 0 < fps <= 60
                or not math.isclose(fps, scale*60, rel_tol=1.e-6)):
            raise ValueError(f"{name} requires a different controller, rig or clock")
        self.end = int(duration)
        self.rate = fps/60
        *groups, time, index, shared = bank.read(skel + 40, "11I")
        count, = bank.read(time, "H")
        if not 2 <= count <= self.end + 1:
            raise ValueError("invalid sparse sample count")
        self.times = bank.read(time+4, f"{count}H")
        if (self.times[0] or abs(self.times[-1] - self.end*self.rate) > .5 or
                any(a >= b for a, b in zip(self.times, self.times[1:]))):
            raise ValueError("invalid sparse clock")
        num, = bank.read(index, "H")
        if shared != index or num != len(rig.slots):
            raise ValueError("mismatched EBO channel map")
        slots = bank.read(index+2, f"{num}H")
        if set(slots) != rig.slots.keys():
            raise ValueError("unexpected EBO channel set")

        first, size, anchor, delta, stride = bank.read(skel + 84, "5I")
        blocks = (count + 7)//8
        if stride != anchor + 7*delta or size != blocks*anchor + (count-blocks)*delta:
            raise ValueError("invalid differential block size")
        bank.check(first, size)
        self.constants = {}
        self.dynamic = {}
        cursor = packed = 0
        for group, ptr in enumerate(groups):
            if not ptr:
                continue
            dynamic, quat = group >= 4, group % 4 == 0
            tag = (b"DL" if dynamic else b"CN") + (b"Q " if quat else b"F1")
            n, = bank.read(ptr + (26 if dynamic else 8), "H")
            keys = slots[cursor:cursor+n]
            cursor += n
            if (bank.read(ptr, "4s")[0] != tag or not n or len(keys) != n
                    or any(rig.slots[key] != quat for key in keys)):
                raise ValueError("invalid EBO channel group")
            if not dynamic:
                src, = bank.read(ptr+4, "I")
                if quat:
                    bank.check(src, 6*n)
                    for j, key in enumerate(keys):
                        self.constants[key] = _absolute(self.data, src+6*j)
                else:
                    values = bank.read(src, f"{n}f")
                    if not all(map(math.isfinite, values)):
                        raise ValueError("nonfinite EBO constant")
                    self.constants.update(zip(keys, values))
                continue

            table, src, block, step, offset = bank.read(ptr + 4, "5I")
            sizes = bank.read(ptr + 24, "5H")
            if (sizes != (count, n, blocks*n, (count-blocks)*n, 3) or block != stride or step != delta
                    or src != first + 2*packed or src + offset != first + anchor + packed):
                raise ValueError("inconsistent differential group")
            width = 3 if quat else 1
            for j, key in enumerate(keys):
                if quat:
                    base, span = bank.read(table + j*2, "2B")
                    low, increment = (base-127.5)/127.5, span/(127.5*63)
                    bias, scale = 0., 1.
                else:
                    bias, scale = bank.read(table + j*8, "2f")
                    if not math.isfinite(bias) or not math.isfinite(scale) or scale < 0:
                        raise ValueError("invalid scalar range")
                    base, span = bank.read(table + n*8 + j*4, "2H")
                    low, increment = 2*base-65535, 2*span/255
                self.dynamic[key] = (quat, packed+j*width, low, increment, bias, scale)
            packed += n*width
        if cursor != num or anchor != ((2*packed+3) & ~3) or delta != ((packed+3) & ~3):
            raise ValueError("incomplete EBO channel layout")
        self.layout = first, anchor, delta, stride

    def sparse(self, names, first_key=0):
        """Start the predictor at the last independent anchor before the requested key."""
        if not 0 <= first_key < len(self.times):
            raise ValueError("invalid starting key")
        columns = [(name, self.keys[name]) for name in names]
        wanted = {k for _, slots in columns for k in slots}
        tracks = [(k, *track) for k, track in self.dynamic.items() if k in wanted]
        values = {k: v for k, v in self.constants.items() if k in wanted}
        first, anchor, delta, stride = self.layout
        raw = {}
        for i in range(first_key - first_key % 8, len(self.times)):
            base = first + i//8 * stride
            row = i % 8
            for k, quat, index, low, step, bias, scale in tracks:
                if not row:
                    offset = base + 2*index
                    raw[k] = (_absolute(self.data, offset) if quat else
                              struct.unpack_from(">H", self.data, offset)[0])
                    value = raw[k]
                else:
                    offset = base + anchor + (row-1)*delta + index
                    if quat:
                        raw[k], value = _delta(raw[k], struct.unpack_from("3B", self.data, offset), low, step)
                    else:
                        raw[k] += low + step*self.data[offset]
                        value = raw[k] + .5*step
                values[k] = value if quat else bias + scale*value
            if i >= first_key:
                yield {name: (values[s[0]] if len(s) == 1 else tuple(values[j] for j in s)) for name, s in columns}

    def frames(self, start=0, stop=None, names=None):
        """Yield an inclusive 60 Hz interval using the authored sparse times."""
        stop = self.end if stop is None else stop
        if not 0 <= start < stop <= self.end:
            raise ValueError("invalid EBO take bounds")
        right = min(bisect_right(self.times, start*self.rate), len(self.times)-1)
        samples = self.sparse(self.keys if names is None else names, right-1)
        a, b = next(samples), next(samples)
        for tick in range(start, stop+1):
            t = self.times[-1] if tick == self.end else min(tick*self.rate, self.times[-1])
            while t > self.times[right]:
                a, b = b, next(samples)
                right += 1
            lo, hi = self.times[right-1:right+1]
            if t == lo or t == hi:
                yield a if t == lo else b
            else:
                f = (t-lo)/(hi-lo)
                yield {k: (_mix(v, b[k], f) if isinstance(v, tuple) else v+f*(b[k]-v)) for k, v in a.items()}
