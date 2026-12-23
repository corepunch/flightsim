"""Cook both door sides and their exits from the paired PoliceQuest getin tracks."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import struct

import numpy as np
import usd_format as usd
from wardrobe_rig import Rig

SCALE = 1.79 / 1.88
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


def unit(v):
    return v / np.linalg.norm(v)


def basis(left, up):
    front = unit(np.cross(left, up))
    return np.column_stack((np.cross(unit(up), front), unit(up), front))


def aim(start, end):
    a, b = unit(start), unit(end)
    if a @ b < -1 + 1e-8:
        axis = unit(np.cross(a, np.eye(3)[np.argmin(np.abs(a))]))
        return 2 * np.outer(axis, axis) - np.eye(3)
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


def pose(mesh, i, handle, indices, bind, rotations, shift, *, passenger=False):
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

    def rotate(name, matrix):
        rotations[indices[name]] = matrix

    def offset(start, end):
        return bind[end] - bind[start]

    # Start clear of the swept panel. Follow the source weight shift,
    # duck below the rail, then settle on the driver's centreline.
    seat = np.array([-.06, .655, -.405])
    root = pelvis * [.72, .82, .76] + [-.04, 0, -1.69]
    root[0] += .12*np.clip((i-8)/4, 0, 1)
    root[1] = max(.60, root[1] - .14*np.clip((i-18)/4, 0, 1))
    root = mix(root, seat, (i-22)/4)
    shift[1] = (root[1] - bind["Pelvis"][1]) / SCALE
    rotate("Pelvis", hips)
    rotate("Spine_1", hips.T @ chest)
    # The clavicles are children of Neck, so the look turns at Head.
    rotate("Head", chest.T @ head)
    spine = root + hips @ offset("Pelvis", "Spine_1")

    def marker(v):
        return v * [.72, .72, .76] + [-.04, .02, -1.69]

    for side, sign, arm, leg in (("L_", 1, 0, 0), ("R_", -1, 203, 200)):
        upper_arm, fore_arm, hand = (side + name for name in ("UpperArm", "ForeArm", "Hand"))
        shoulder = spine + chest @ offset("Spine_1", upper_arm)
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
        upper, lower = offset(upper_arm, fore_arm), offset(fore_arm, hand)
        bend = elbow-shoulder + chest @ [sign*.14, -.18, -.12]
        u, v = limb(shoulder, (np.linalg.norm(upper), np.linalg.norm(lower)), wrist, bend)
        humerus = aim(chest @ upper, u) @ chest
        forearm = aim(humerus @ lower, v) @ humerus
        rotate(upper_arm, chest.T @ humerus)
        rotate(fore_arm, humerus.T @ forearm)
        if sign == 1 and grip > 0:
            fingers = unit(offset(hand, side+"Finger"))
            palm = forearm @ fingers
            toward = unit(handle-(shoulder+u+v))
            rotate(hand, aim(fingers, forearm.T @ mix(palm, toward, grip)))

        thigh_name, calf_name, foot_name = (side + name for name in ("Thigh", "Calf", "Foot"))
        hip = root + hips @ offset("Pelvis", thigh_name)
        ankle = marker(point(167+leg, 169+leg, 170+leg, 172+leg))
        knee = marker(point(189+leg, 190+leg, 198+leg, 204+leg))
        lift = (i-23)/3 if sign == 1 else (i-18)/4
        ankle = mix(ankle, np.array([.59, .52, -.405-sign*.115]), lift)
        shin, foot = offset(thigh_name, calf_name), offset(calf_name, foot_name)
        bend = knee-hip + hips @ [sign*.045, 0, .32]
        u, v = limb(hip, (np.linalg.norm(shin), np.linalg.norm(foot)), ankle, bend)
        thigh = aim(hips @ shin, u) @ hips
        calf = aim(thigh @ foot, v) @ thigh
        rotate(thigh_name, hips.T @ thigh)
        rotate(calf_name, thigh.T @ calf)
        toe = point(183+leg, 184+leg)-point(157+leg, 163+leg)
        bind_toe = offset(foot_name, side+"Toe0")
        foot_yaw = basis(np.cross(UP, toe), UP) @ basis(np.cross(UP, bind_toe), UP).T
        rotate(foot_name, calf.T @ foot_yaw)
    return [root[2], -root[0]]


def passenger_track(rig, indices, r, shift, samples, driver_pose):
    swapped = [indices[name.replace("L_", "R_", 1) if "L_" in name else
                       name.replace("R_", "L_", 1)] for name in rig.names]
    reflect = np.diag([-1, 1, 1])
    r = reflect @ r[:, swapped] @ reflect
    samples = [dict(offset=[-s["offset"][0], s["offset"][1]], opening=s["opening"]) for s in samples]

    # Both takes settle in the same driving pose. Express it in the right
    # door's inward-facing frame before baking the slide across the cabin.
    turn = np.diag([-1, 1, -1])
    seated = driver_pose.copy()
    seated[0] = turn @ seated[0]
    rest_root = rig.rest[0, :3, 3]
    seated_shift = turn @ (rest_root + shift[-1]) - rest_root
    shift = shift @ reflect
    t, q = rig.clip(np.concatenate((r, seated[None])), np.concatenate((shift, seated_shift[None])))
    passenger, driver = q[-2:]
    seat = np.array(samples[-1]["offset"])
    slide_t, slide_q = [], []
    for frame in range(1, 13):
        x = frame/12
        weight = x*x*(3-2*x)
        slide = mix(t[-2], t[-1], weight)
        slide[0, 1] += .065*4*weight*(1-weight)/SCALE
        rotation = mix(passenger, driver, weight)
        slide_t.append(slide)
        slide_q.append(rotation / np.linalg.norm(rotation, axis=-1, keepdims=True))
        offset = mix(seat, seat*[-1, 1], weight)
        samples.append(dict(offset=np.round(offset, 4).tolist(), opening=0.0))
    return np.concatenate((t[:-1], slide_t)), np.concatenate((q[:-1], slide_q)), samples


def bake(rig, t, q, samples, out, suffix=""):
    # Reverse the completed fit so hand contact, foot placement and the door
    # stay on the same frame. Both takes play from time zero in the game.
    for name, step in (("car-entry", 1), ("car-exit", -1)):
        name += suffix
        scene = usd.skeleton(rig.paths, rig.bind, rig.rest, (t[::step], q[::step]))
        usd.cook("\n".join(scene + ["}", ""]), name+".usdz", out)
    (out/("car-entry"+suffix+".json")).write_text(json.dumps(samples, separators=(",", ":"))+"\n")


def cook(rig, policequest, out):
    models = policequest/"Resources/models"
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

    data = Path(__file__).resolve().parents[2]/"data"
    sedan = json.loads((data/"vehicles/harbor-panel-sedan.json").read_text())
    hinge = next(h for h in sedan["hinges"] if h["name"] == "frontLeft")
    out.mkdir(parents=True, exist_ok=True)
    indices = {name: index for index, name in enumerate(rig.names)}
    bind = {name: point * SCALE for name, point in rig.points.items()}
    shift = np.zeros((len(actor), 3))
    r = np.tile(np.eye(3), (len(actor), len(rig.names), 1, 1))
    right_r = r.copy()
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
        position = pose(actor[i], i, handle, indices, bind, r[i], shift[i])
        pose(actor[i], i, handle, indices, bind, right_r[i], shift[i], passenger=True)
        samples.append(dict(offset=np.round(position, 4).tolist(), opening=round(float(fraction), 4)))
    for rotations in (r, right_r):
        product = rotations @ rotations.swapaxes(-1, -2)
        np.testing.assert_allclose(product, np.broadcast_to(np.eye(3), rotations.shape), atol=1e-6)
    right_t, right_q, right_samples = passenger_track(rig, indices, right_r, shift, samples, r[-1])
    t, q = rig.clip(r, shift)
    bake(rig, t, q, samples, out)
    bake(rig, right_t, right_q, right_samples, out, "-right")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("policequest", type=Path)
    parser.add_argument("--basemesh", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    cook(Rig(args.basemesh), args.policequest, args.output)


if __name__ == "__main__":
    main()
