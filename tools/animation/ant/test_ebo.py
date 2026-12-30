import math
import os
from pathlib import Path
import struct
from types import SimpleNamespace
import unittest

from ebo import Bank, Clip, PlayerRig, PlantCurves, PLANT_CURVES, operator_stack, plant_settings, _components, _mix
from pose import IDENTITY, multiply, rotate
from preview import binding, encode, leg_length, NBA_REVIEW, nba_stream


def body(name, size):
    bank = Bank.__new__(Bank)
    bank.data = bytearray(size)
    bank.end = size
    bank.assets = {name: 128}
    return bank


def example():
    # Two constant channels in reversed Y/X order, a fixed rotation and
    # a quaternion/scalar pair with one sparse interval and two anchors.
    bank = body("step", 568)
    rig = SimpleNamespace(signature=123, slots={20: True, 0: False, 1: False, 2: False, 4: True},
                          channels={"Hips.q": (4,), "Hips.t": (0, 1, 2), "Spine.q": (20,)})
    data = bank.data
    struct.pack_into(">I3f", data, 184, 212, 20, 30, .5)
    struct.pack_into(">4sI", data, 224, b"SKEL", 123)
    struct.pack_into(">11I", data, 252, 340, 352, 0, 0, 364, 400, 0, 0, 436, 460, 460)
    struct.pack_into(">5I", data, 296, 520, 48, 8, 4, 36)
    struct.pack_into(">4sIH", data, 340, b"CNQ ", 496, 1)
    struct.pack_into(">4sIH", data, 352, b"CNF1", 504, 2)
    struct.pack_into(">4s5I5H", data, 364, b"DLQ ", 480, 520, 36, 4, 8, 10, 1, 2, 8, 3)
    struct.pack_into(">4s5I5H", data, 400, b"DLF1", 484, 526, 36, 4, 5, 10, 1, 2, 8, 3)
    struct.pack_into(">12H", data, 436, 10, 0, 0, *range(2, 11))
    struct.pack_into(">6H", data, 460, 5, 20, 1, 0, 4, 2)
    struct.pack_into(">2B", data, 480, 127, 1)
    struct.pack_into(">ffHH", data, 484, 2, .25, 32768, 255)
    identity = (0x7fff, 0x7fff, 0x7ffe)
    struct.pack_into(">3H", data, 496, *identity)
    struct.pack_into(">2f", data, 504, 8, 7)
    struct.pack_into(">4H", data, 520, *identity, 10)
    data[528:556] = bytes([125, 127, 127, 1])*7
    struct.pack_into(">4H", data, 556, 0x7ff0, 0x7ff0, 0x7ff0, 50)
    data[564:568] = bytes([125, 127, 127, 1])
    return bank, rig


class EboTests(unittest.TestCase):
    def test_packed_quaternion_and_sparse_interpolation(self):
        self.assertEqual(_components(0x1234, 0x5678, 0x9abc, 4), (0x123, 0x567, 0x9ab, 0x48c))
        self.assertEqual(_components(125, 127, 127, 2), (31, 31, 31, 31))
        c = Clip(*example(), "step")
        frames = list(c.frames())
        self.assertEqual(len(frames), 21)
        self.assertEqual(frames[0], {"Hips.t": (7, 8, 4.5), "Hips.q": IDENTITY, "Spine.q": IDENTITY})
        self.assertEqual([frames[j]["Hips.t"][2] for j in (2, 4, 16, 18, 20)], [5, 5.5, 10, 14.5, 15.5])
        self.assertEqual(list(c.frames(15, 20)), frames[15:])
        self.assertEqual(list(c.frames(18, 20)), frames[18:])
        self.assertEqual(next(c.sparse(["Hips.t"], 9))["Hips.t"], (7, 8, 15.5))
        for frame in frames:
            self.assertAlmostEqual(math.hypot(*frame["Hips.q"]), 1.)
            self.assertGreater(abs(frame["Hips.q"][3]), .99999)
        self.assertEqual(_mix(IDENTITY, (0., 0., 0., -1.), .5), IDENTITY)
        self.assertEqual(set(next(Clip(*example(), "step", joints={"Hips"}).frames())), {"Hips.q", "Hips.t"})

    def test_packed_plant_curves_and_operator_parameters(self):
        bank = body("Footplantpre_Left", 512)
        bank.assets.update(Footplantpre_Right=192, Footplantpost_Left=256, Footplantpost_Right=320)
        for offset in (160, 224):
            struct.pack_into(">4f", bank.data, offset, .5, .25, .125, 3.)
        for offset in (288, 352):
            struct.pack_into(">f", bank.data, offset, 12.)
        ref = {s+p: ((0, y, 0), IDENTITY) for s in ("Left", "Right")
               for p, y in (("Foot", .375), ("ToeBase", .125))}
        plant = PlantCurves(plant_settings(bank), ref, 2.)
        self.assertEqual(struct.unpack("<3f", plant.header(30)), (.0625, .0625, 1.875))
        samples = dict(zip(PLANT_CURVES, [.25, -.0001, .5, .125, .375, .25, .125, .5]))
        self.assertEqual(struct.unpack("<hHhHhHhH", plant.pack(samples, 30)),
                         (-512, 0, 1536, 1920, 0, 3840, 0, 7680))
        for bad in (float("nan"), 100.):
            with self.assertRaises(ValueError):
                plant.pack({**samples, "RightToeBase.vel": bad}, 30)
        struct.pack_into(">f", bank.data, 352, 8.)
        with self.assertRaises(ValueError):
            plant_settings(bank)

    def test_fractional_clock_and_terminal_pose(self):
        bank, rig = example()
        struct.pack_into(">3f", bank.data, 188, 17, 36, .6)
        c = Clip(bank, rig, "step")
        frames = list(c.frames())
        self.assertEqual(len(frames), 18)
        self.assertAlmostEqual(frames[1]["Hips.t"][2], 4.8)
        self.assertEqual(list(c.frames(15, 17)), frames[15:])
        self.assertEqual(frames[-1]["Hips.t"][2], 15.5)

    def test_mismatch_and_bounds(self):
        for offset, fmt, value in [(228, "I", 42), (252, "I", 32), (296, "I", 521), (300, "I", 44),
                                   (364, "4s", b"BAD "), (376, "I", 40), (396, "H", 1),
                                   (408, "I", 522), (442, "H", 0), (464, "H", 20),
                                   (488, "f", math.nan), (504, "f", math.inf), (520, "H", 65535)]:
            bank, rig = example()
            struct.pack_into(">" + fmt, bank.data, offset, value)
            with self.subTest(offset=offset), self.assertRaises(ValueError):
                list(Clip(bank, rig, "step").frames())
        with self.assertRaises(ValueError):
            next(Clip(*example(), "step").frames(0, 21))
        for selection in ((), NBA_REVIEW*2):
            with self.assertRaises(ValueError):
                next(nba_stream(None, selection))

    def test_skeleton_dof_binding_and_parent_order(self):
        bank = body("NBAPlayer", 872)
        data = bank.data
        struct.pack_into(">4I", data, 156, 228, 260, 320, 512)
        struct.pack_into(">3I", data, 200, 1, 1, 360)
        struct.pack_into(">I", data, 232, 428)
        struct.pack_into(">IH", data, 244, 208, 1)
        struct.pack_into(">I", data, 284, 440)
        struct.pack_into(">IIIH", data, 296, 228, 0, 123, 1)
        struct.pack_into(">HHIII", data, 324, 2, 0, 360, 364, 448)
        struct.pack_into(">HHII", data, 360, 65535, 0, 390, 406)
        struct.pack_into("10s", data, 390, b"Reference")
        struct.pack_into("5s", data, 406, b"Hips")
        struct.pack_into("7s", data, 428, b"Hips.q")
        struct.pack_into("8s", data, 440, b"AnimRig")
        struct.pack_into(">I8xI", data, 512, 360, 128)
        for i in range(2):
            start = 128 + i*48
            struct.pack_into(">4I", data, 452 + i*36, 7, start, start+32, start+16)
            struct.pack_into(">12f", data, 512+start, 1, 1, 1, 0, 0, i, 0, 0, *IDENTITY)
        rig = PlayerRig(bank)
        self.assertEqual(rig.slots, {52: True})
        self.assertEqual(rig.evaluate(rig.chain(["Hips"]), {})["Hips"], ((0, 1, 0), IDENTITY))
        struct.pack_into(">H", data, 362, 1)
        with self.assertRaises(ValueError):
            PlayerRig(bank)


@unittest.skipUnless(os.environ.get("NBALIVE08"), "optional local NBA Live 08 image")
class ReferenceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = Path(os.environ["NBALIVE08"])
        cls.common = Bank(path, "common")
        cls.rig = PlayerRig(cls.common)
        cls.loco = Bank(path, "newlocomotion")
        cls.entrance = Bank(path, "createplayer")

    def test_foot_plant_operator_stack(self):
        stack = list(operator_stack(self.common, self.rig))
        self.assertEqual(len(stack), 34)
        names = [name for name, _, _ in stack]
        self.assertEqual(names[28], "HumanIK")
        for i, side in enumerate(("Left", "Right")):
            pre, ptr, before = stack[17+i]
            post, target, after = stack[29+i]
            self.assertEqual((pre, post), ("Footplantpre_"+side, "Footplantpost_"+side))
            self.assertEqual((ptr, target), (self.common.assets[pre], self.common.assets[post]))
            self.assertEqual(names[19+i], "ContactPoint_"+side+"Foot")
            self.assertEqual((len(before), len(after)), (19, 12))
            for j, (patch, joint, effector) in enumerate((("Foot", "Foot", "Ankle"), ("Toe", "ToeBase", "Foot"))):
                key = side+patch
                signal = side+joint
                flag = "Is"+key+"Planted"
                self.assertEqual(before[j*7:j*7+7], (flag, signal+".vel", signal+".height", key+"Weight",
                                 key+"Plant", "Character_Ctrl_"+side+effector+"Effector", key+"DeltaTranslate"))
                self.assertEqual(after[j*5:j*5+5], (flag, "Prev"+flag, "GlobalMatrix."+signal,
                                 key+"Plant", key+"Weight"))
            self.assertIn("FootIKReachModifier", before)
            self.assertIn("DeltaTime", after)
        pre, post = plant_settings(self.common)
        for actual, expected in zip(pre+post, (.432, .172, .1, 3., 12.)):
            self.assertAlmostEqual(actual, expected)

    def test_plant_stream_preserves_motion_and_adds_one_marker_set(self):
        mapping = binding(bare_hands=True)
        chain = self.rig.chain(n for n, _ in mapping.values())
        reference = self.rig.evaluate(chain, {})
        plant = PlantCurves(plant_settings(self.common), reference, leg_length(reference))
        name = NBA_REVIEW[0][0]
        clip = Clip(self.loco, self.rig, name, joints={n for n, _ in chain}, extra=PLANT_CURVES)
        raw = encode(self.rig, reference, clip, 2, mapping, stop=6)
        ik = encode(self.rig, reference, clip, 2, mapping, stop=6, plant=plant)
        stride = 20 + 8*len(set(mapping.values()))
        pos = len(raw)-7*stride
        self.assertEqual(raw[:pos], ik[:pos])
        self.assertEqual(ik[pos:pos+12], plant.header(30))
        self.assertEqual(len(ik)-len(raw), 12+7*16)
        for i, sample in enumerate(clip.frames(0, 6)):
            a, b = pos+i*stride, pos+12+i*(stride+16)
            self.assertEqual(raw[a:a+stride], ik[b:b+stride])
            self.assertEqual(ik[b+stride:b+stride+16], plant.pack(sample, 30))

    def test_marker_clock(self):
        # Compare displacement over a full source interval, at the same
        # instant in the render stream, against both alternative clocks.
        chain = self.rig.chain(["LeftToeBase", "RightToeBase"])
        length = leg_length(self.rig.evaluate(chain, {}))
        error = [0., 0., 0.]
        count = 0
        for name, _, start, stop in NBA_REVIEW:
            bank = self.loco if name in self.loco.assets else self.entrance
            clip = Clip(bank, self.rig, name, joints={n for n, _ in chain}, extra=PLANT_CURVES)
            step = round(1/clip.rate)
            self.assertEqual(step, 2)
            frames = [(self.rig.evaluate(chain, s), s) for s in clip.frames(start, stop)]
            for j in range(step, len(frames)-step, step):
                pose, sample = frames[j]
                for key in PLANT_CURVES[1::2]:
                    joint = key[:-4]
                    for k, other in enumerate((j+step, j-step, j+1)):
                        d = math.dist(pose[joint][0], frames[other][0][joint][0])
                        error[k] += ((d-sample[key])/length)**2
                    count += 1
        self.assertEqual(count, 1560)
        self.assertLess(math.sqrt(error[0]/count), .004)
        self.assertLess(error[0]*10, min(error[1:]))

    def test_complete_body_bank(self):
        joints = {n for n, _ in self.rig.chain(m for m, _ in binding(bare_hands=True).values())}
        count = keys = 0
        for name, pos in self.loco.assets.items():
            if self.loco.data[pos+96:pos+100] != b"SKEL":
                continue
            if name in ("hand_l_15_ok", "hand_r_15_ok"):
                with self.assertRaises(ValueError):
                    Clip(self.loco, self.rig, name)
                continue
            c = Clip(self.loco, self.rig, name, joints=joints)
            count += 1
            keys += sum(1 for _ in c.sparse(c.keys))
        self.assertEqual((count, keys), (524, 30361))

    def test_review_ankles_against_independent_effectors(self):
        rig = self.rig
        chain = rig.chain(["LeftToeBase", "RightToeBase"])
        reference = rig.evaluate(chain, {})
        leg = sum(math.dist(reference[a][0], reference[b][0])
                  for a, b in (("LeftUpLeg", "LeftLeg"), ("LeftLeg", "LeftFoot")))
        checked = duration = 0
        for name, repeats, start, stop in NBA_REVIEW:
            bank = self.loco if name in self.loco.assets else self.entrance
            clip = Clip(bank, rig, name)
            stop = stop or clip.end
            duration += repeats * (stop-start)
            for t, sample in zip(clip.times, clip.sparse(clip.keys)):
                if not start*clip.rate <= t <= stop*clip.rate:
                    continue
                pose = rig.evaluate(chain, sample)
                root, heading = pose["AITrajectory"]
                for side in ("Left", "Right"):
                    foot, toe = side+"Foot", side+"ToeBase"
                    eff = side+"AnkleEffectorAux"
                    point, q = pose[foot]
                    target = rotate(heading, sample[eff+".t"])
                    target = tuple(a+b for a, b in zip(root, target))
                    goal = multiply(heading, sample[eff+".q"])
                    dot = abs(sum(x*y for x, y in zip(q, goal)))
                    self.assertLess(math.dist(point, target)/leg, .008, (name, t, side))
                    self.assertLess(math.degrees(2*math.acos(min(1., dot))), 1.25, (name, t, side))
                    for key in (foot, toe):
                        self.assertLess(abs(pose[key][0][1] - sample[key+".height"])/leg, .006, (name, t, key))
                    checked += 1
        self.assertEqual((duration, checked), (1114, 800))
