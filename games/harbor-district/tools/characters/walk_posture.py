"""Transfer a crouched walk to standing posture while keeping its footfalls."""
import numpy as np

from wardrobe_actions import aim, rx, rz, unit


def relax_arm(rig, side, world, rest):
    """Keep the original counter-swing in the idle pose's elbow plane."""
    upper, fore, hand = (side+n for n in ('UpperArm','ForeArm','Hand'))
    arm = rig.points[fore]-rig.points[upper]
    lower = rig.points[hand]-rig.points[fore]

    def angle(v, axis):
        return np.arctan2(v[:,axis],-v[:,1])

    # The action pose folds the forearm across the chest. Restore the
    # relaxed lateral bend, retaining elbow flexion through the stride.
    neutral = angle(rest[fore] @ lower,0)-angle(rest[upper] @ arm,0)
    bend = angle(world[fore] @ lower,0)-angle(world[upper] @ arm,0)
    turn = np.array([rz(a) for a in neutral[:-1].mean()-bend])
    for name in (fore,hand):
        world[name] = turn @ world[name]

    # Scale the action's long backswing to a relaxed reach of one
    # forearm from vertical. Keep the timing and the original arc.
    reach = world[upper] @ arm + world[fore] @ lower
    pitch = angle(reach,2)
    span = np.ptp(reach[:-1,2])/2
    scale = min(1.,np.linalg.norm(lower)/span) if span else 1.
    turn = np.array([rx(a) for a in (1-scale)*(pitch-pitch[:-1].mean())])
    for name in (upper,fore,hand):
        world[name] = turn @ world[name]


def standing_walk(rig, world, positions, offset, idle, soles, shoe_width):
    """Use the family's neutral posture and the take's own cyclic motion."""
    rest, standing = idle
    # Retain the variation in pitch, roll and yaw. Remove the persistent
    # forward lean and depressed shoulders of the action stance.
    def pitch(r):
        return np.arctan2(r[:-1, 2, 1], r[:-1, 1, 1]).mean()

    for name in ('Pelvis', 'Spine_1', 'Spine_2', 'Neck', 'Head'):
        world[name] = rx(pitch(rest[name])-pitch(world[name])) @ world[name]

    # Recenter the support tracks a shoe width apart. A constant translation
    # preserves lateral motion through heel strike, toe off and swing.
    targets = {}
    limits = []
    for side, sign in (('L_', 1), ('R_', -1)):
        clavicle = 'Bip01_'+side+'Clavicle'
        span = rig.points[side+'UpperArm']-rig.points[clavicle]
        current = (world[clavicle][:-1] @ span).mean(0)
        neutral = (rest[clavicle][:-1] @ span).mean(0)
        world[clavicle] = aim(current, neutral) @ world[clavicle]

        relax_arm(rig,side,world,rest)

        thigh, foot = side+'Thigh', side+'Foot'
        ankle = positions[foot].copy()
        planted = soles[side][:-1] < .015
        ankle[:, 0] += sign*shoe_width/2 - np.median(ankle[:-1, 0][planted])
        targets[side] = ankle
        hip = positions['Pelvis'] + world['Pelvis'] @ (rig.points[thigh]-rig.points['Pelvis'])
        # Use standing reach so even the longest step retains a soft knee.
        reach = np.linalg.norm(standing[foot]-standing[thigh], axis=1).mean()
        delta = ankle-hip
        limits.append(ankle[:, 1]+np.sqrt(reach**2-delta[:, 0]**2-delta[:, 2]**2)
                      - (hip[:, 1]-positions['Pelvis'][:, 1]))

    # Smooth the change of support across the loop, staying below the
    # height both feet can reach. Preserve the recorded pelvis sway.
    cap = np.minimum(*limits)[:-1]
    height = cap.copy()
    for _ in range(6):
        height = (np.roll(height, -1)+2*height+np.roll(height, 1))/4
    height -= np.max(height-cap)
    offset[:, 1] += np.r_[height, height[0]]-positions['Pelvis'][:, 1]

    # Two-link solve in the travel plane. Transport the source twist to
    # each segment, leaving the foot and toe world rotations untouched.
    for side, ankle in targets.items():
        thigh, calf, foot = (side+n for n in ('Thigh', 'Calf', 'Foot'))
        upper = rig.points[calf]-rig.points[thigh]
        lower = rig.points[foot]-rig.points[calf]
        hip = offset + rig.points['Pelvis'] + world['Pelvis'] @ (rig.points[thigh]-rig.points['Pelvis'])
        for i, delta in enumerate(ankle-hip):
            length = np.linalg.norm(delta)
            axis = delta/length
            pole = unit(np.array([0., 0., 1.])-axis[2]*axis)
            along = (upper@upper-lower@lower+length**2)/(2*length)
            knee = axis*along + pole*np.sqrt(upper@upper-along**2)
            for name, bone, goal in ((thigh, upper, knee), (calf, lower, delta-knee)):
                r = world[name][i]
                world[name][i] = aim(r @ bone, goal) @ r
