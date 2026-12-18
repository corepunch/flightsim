"""Cook both door sides and their exits from the paired PoliceQuest getin tracks."""
import argparse
import ast
from hashlib import sha256
import json
from pathlib import Path
import re
from dataclasses import dataclass
import struct
import subprocess

import numpy as np
import harbor_mixamo_format as usd

SCALE = 1.79 / 1.82
UP = np.array([0., 1., 0.])


def frames(path, checksum):
    data = path.read_bytes()
    # The landmarks below refer to this exact vertex order.
    if sha256(data).hexdigest() != checksum:
        raise ValueError(f"{path}: expected PoliceQuest ecfcaee")
    header = struct.unpack_from("<17i", data)
    result = []
    for i in range(header[10]):
        offset = header[14] + i*header[4]
        if data[offset+24:offset+29] == b"getin":
            transform = np.frombuffer(data, "<f4", 6, offset)
            mesh = np.frombuffer(data, "u1", 4*header[6], offset+40).reshape(-1, 4)
            result.append(mesh[:, :3]*transform[:3] + transform[3:])
    assert len(result) == 36
    return np.array(result, dtype=float)


@dataclass
class PlayerRig:
    paths: list
    bind: np.ndarray
    rest: np.ndarray

    def __post_init__(self):
        self.names = [p.split("/")[-1] for p in self.paths]
        self.points = dict(zip(self.names, self.bind[:, :3, 3]*SCALE))
        self.offsets = dict(zip(self.names, self.rest[:, :3, 3]*SCALE))

    @classmethod
    def load(cls, directory):
        # Use the shipped bind, so rebuilding an entry needs no external BVHs.
        source = subprocess.check_output(["usdcat", directory/"player.usdz"], text=True)

        def field(name):
            return ast.literal_eval(re.search(rf"\b{name} = (\[.*\])", source)[1])

        return cls(field("joints"), np.array(field("bindTransforms")).transpose(0, 2, 1),
                   np.array(field("restTransforms")).transpose(0, 2, 1))


def unit(v):
    return v / np.linalg.norm(v)


def basis(left, up):
    front = unit(np.cross(left, up))
    return np.column_stack((np.cross(unit(up), front), unit(up), front))


def aim(start, end):
    a, b = unit(start), unit(end)
    x, y, z = np.cross(a, b)
    cross = np.array([[0, -z, y], [z, 0, -x], [-y, x, 0]])
    return np.eye(3) + cross + cross @ cross / (1 + a @ b)


def limb(base, lengths, target, bend):
    # Solve at Harbor limb lengths, using the original elbow or knee
    # to pick the side of the reach plane.
    a, b = lengths
    direction = unit(target-base)
    reach = np.clip(np.linalg.norm(target-base), abs(a-b)+.001, a+b-.001)
    along = (a*a-b*b+reach*reach)/(2*reach)
    pole = unit(bend - direction*(bend @ direction))
    joint = direction*along + pole*np.sqrt(a*a-along*along)
    return joint, direction*reach-joint


def mix(a, b, weight):
    return a + (b-a)*np.clip(weight, 0, 1)


def pose(mesh, i, handle, rig, rotations, translations, *, passenger=False):
    # Express all landmarks in the player's bind axes. Facing the door,
    # +X points toward the hood and +Z points into the cabin.
    def point(*indices):
        return mesh[list(indices)].mean(axis=0)[[1, 2, 0]]
    pelvis = point(34, 35, 237, 238)
    shoulders = point(36, 37, 239, 240)
    hips = basis(point(34, 35)-point(237, 238), UP)
    chest = basis(point(36, 37)-point(239, 240), shoulders-pelvis)
    # Keep the outside shoulder in the opening as the shorter Harbor
    # arm draws the panel in. Straighten again once the latch catches.
    lean = np.clip(min((i-19)/4, (28-i)/5), 0, 1)
    chest = aim(UP, [0, 1, -.33*lean]) @ chest
    head = basis(point(103)-point(306), point(19)-point(6, 14))
    bind, rest = rig.points, rig.offsets

    def rotate(name, matrix):
        rotations[rig.names.index(name)] = matrix

    # Start clear of the swept panel. Follow the source weight shift,
    # duck below the rail, then settle on the driver's centreline.
    seat = np.array([-.06, .655, -.405])
    root = pelvis * [.72, .82, .76] + [-.04, 0, -1.69]
    root[0] += .12*np.clip((i-8)/4, 0, 1)
    root[1] = max(.60, root[1] - .14*np.clip((i-18)/4, 0, 1))
    root = mix(root, seat, (i-22)/4)
    translations[0, 1] = root[1]/SCALE
    rotate("Hips", hips)
    rotate("Spine", hips.T @ chest)
    rotate("Neck", chest.T @ head)

    def marker(v):
        return v * [.72, .72, .76] + [-.04, .02, -1.69]

    for side, sign, arm, leg in (("Left", 1, 0, 0), ("Right", -1, 203, 200)):
        shoulder = root + hips @ rest["Spine"] + chest @ (bind[side+"Arm"]-bind["Spine"])
        wrist = marker(point(72+arm, 73+arm, 75+arm, 77+arm))
        elbow = marker(point(207+leg, 208+leg, 210+leg, 215+leg))
        # Left hand takes the handle, then the inside pull. Each hand
        # releases separately before reaching the wheel.
        if sign == 1:
            grip = min((i-2)/3, (31-i)/3)
            wrist = mix(wrist, handle+.10*unit(shoulder-handle), grip)
        else:
            wrist = mix(wrist, np.array([-.04, 1.12, -1.05]), min((i-4)/4, (19-i)/3))
        # On the passenger side, bring the free hand into the lap while
        # the hand on the door finishes pulling it shut.
        hold = [.29, .80, -.405-sign*.16] if passenger else [.32, 1.01, -.408-sign*.14]
        wrist = mix(wrist, hold, (i-(30 if sign == 1 else 20))/5)
        upper, lower = rest[side+"ForeArm"], rest[side+"Hand"]
        bend = elbow-shoulder + chest @ [sign*.14, -.18, -.12]
        u, v = limb(shoulder, (np.linalg.norm(upper), np.linalg.norm(lower)), wrist, bend)
        humerus = aim(chest @ upper, u) @ chest
        forearm = aim(u, v) @ humerus
        rotate(side+"Arm", chest.T @ humerus)
        rotate(side+"ForeArm", humerus.T @ forearm)
        if sign == 1 and grip > 0:
            palm = forearm[:, 0]
            toward = unit(handle-(shoulder+u+v))
            rotate("LeftHand", aim([1., 0., 0.], forearm.T @ mix(palm, toward, grip)))

        hip = root + hips @ rest[side+"UpLeg"]
        ankle = marker(point(167+leg, 169+leg, 170+leg, 172+leg))
        knee = marker(point(189+leg, 190+leg, 198+leg, 204+leg))
        lift = (i-23)/3 if sign == 1 else (i-18)/4
        ankle = mix(ankle, np.array([.59, .52, -.405-sign*.115]), lift)
        shin, foot = rest[side+"Leg"], rest[side+"Foot"]
        bend = knee-hip + hips @ [sign*.045, 0, .32]
        u, v = limb(hip, (np.linalg.norm(shin), np.linalg.norm(foot)), ankle, bend)
        thigh = aim(hips @ shin, u) @ hips
        calf = aim(u, v) @ thigh
        rotate(side+"UpLeg", hips.T @ thigh)
        rotate(side+"Leg", thigh.T @ calf)
        toe = point(183+leg, 184+leg)-point(157+leg, 163+leg)
        rotate(side+"Foot", calf.T @ basis(np.cross(UP, toe), UP))
    return [root[2], -root[0]]


def passenger_track(rig, t, r, samples, driver_pose):
    swapped = [rig.names.index("Right"+name[4:] if name.startswith("Left") else
                               "Left"+name[5:] if name.startswith("Right") else name)
               for name in rig.names]
    reflect = np.diag([-1, 1, 1])
    r = reflect @ r[:, swapped] @ reflect
    rest = rig.rest[:, :3, 3]
    # Keep the original bind lengths even where the rig is slightly asymmetric.
    t = rest + (t-rest)[:, swapped] @ reflect
    samples = [dict(offset=[-s["offset"][0], s["offset"][1]], opening=s["opening"]) for s in samples]

    # Both takes settle in the same driving pose. Express it in the right
    # door's inward-facing frame before baking the slide across the cabin.
    seated = driver_pose.copy()
    seated[0] = np.diag([-1, 1, -1]) @ seated[0]
    q = usd.quaternions(np.concatenate((r, seated[None])))
    passenger, driver = q[-2:]
    seat = np.array(samples[-1]["offset"])
    slide_t, slide_q = [], []
    for frame in range(1, 13):
        x = frame/12
        weight = x*x*(3-2*x)
        slide = t[-1].copy()
        slide[0, 1] += .065*4*weight*(1-weight)/SCALE
        rotation = mix(passenger, driver, weight)
        slide_t.append(slide)
        slide_q.append(rotation / np.linalg.norm(rotation, axis=-1, keepdims=True))
        offset = mix(seat, seat*[-1, 1], weight)
        samples.append(dict(offset=np.round(offset, 4).tolist(), opening=0.0))
    return np.concatenate((t, slide_t)), np.concatenate((q[:-1], slide_q)), samples


def bake(rig, t, q, samples, out, suffix=""):
    # Reverse the completed fit so hand contact, foot placement and the door
    # stay on the same frame. Both takes play from time zero in the game.
    for name, step in (("car-entry", 1), ("car-exit", -1)):
        name += suffix
        scene = usd.skeleton(rig.paths, rig.bind, rig.rest, (t[::step], q[::step]))
        usd.cook("\n".join(scene + ["}", ""]), name+".usdz", out)
    (out/("car-entry"+suffix+".json")).write_text(json.dumps(samples, separators=(",", ":"))+"\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("policequest", type=Path)
    args = parser.parse_args()
    models = args.policequest/"Resources/models"
    actor = frames(models/"actors/cop1/tris.md2", "61b2d9f9bf3d93e46563694388121c4b52921ebb3a3504cb9491b0067470532c")
    car = frames(models/"cars/car1/tris.md2", "4822ab0c7b4d08405e321c50485ba2ce8aac706ee128915bfba407a57ae17fbc")
    # Fit the rotation of the moving vertices in plan view. Normalize to
    # the original full swing and apply Harbor's own pivot and travel.
    moving = np.linalg.norm(car[16]-car[0], axis=1) > .10
    door = car[:, moving, :2]
    door -= door.mean(axis=1, keepdims=True)
    x, y = door.transpose(2, 0, 1)
    angle = np.arctan2(y @ x[0]-x @ y[0], x @ x[0]+y @ y[0])
    opening = np.clip(angle/angle[16], 0, 1)
    opening[opening < .01] = 0

    data = Path(__file__).resolve().parents[1]/"Data"
    sedan = json.loads((data/"Vehicles/harbor-panel-sedan.json").read_text())
    hinge = next(h for h in sedan["hinges"] if h["name"] == "frontLeft")
    out = data/"People"
    rig = PlayerRig.load(out)
    t = np.tile(rig.rest[:, :3, 3], (len(actor), 1, 1))
    r = np.tile(np.eye(3), (len(actor), len(rig.names), 1, 1))
    right_t, right_r = t.copy(), r.copy()
    samples = []
    for i, fraction in enumerate(opening):
        angle = fraction * hinge["radians"]
        x, _, z = hinge["pivot"]
        # Move the palm around the trailing edge onto the window ledge.
        inside = np.clip((i-8)/3, 0, 1)
        along = mix(.794, .96, inside) - .36*np.clip((i-16)/5, 0, 1)
        across = mix(-.045, .12, inside)
        handle = np.array([-z-along*np.cos(angle)+across*np.sin(angle), .898+.095*inside,
                           x+along*np.sin(angle)+across*np.cos(angle)])
        position = pose(actor[i], i, handle, rig, r[i], t[i])
        pose(actor[i], i, handle, rig, right_r[i], right_t[i], passenger=True)
        samples.append(dict(offset=np.round(position, 4).tolist(), opening=round(float(fraction), 4)))
    for rotations in (r, right_r):
        product = rotations @ rotations.swapaxes(-1, -2)
        np.testing.assert_allclose(product, np.broadcast_to(np.eye(3), rotations.shape), atol=1e-6)
    right_t, right_q, right_samples = passenger_track(rig, right_t, right_r, samples, r[-1])
    bake(rig, t, usd.quaternions(r), samples, out)
    bake(rig, right_t, right_q, right_samples, out, "-right")


if __name__ == "__main__":
    main()
