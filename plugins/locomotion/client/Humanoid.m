#include "../Locomotion.h"
#include <math.h>
#include <string.h>

// MARK: - Bind calibration

static const double Turn = 6.283185307179586;
static const simd_double3 AxisX = {1, 0, 0};
static const simd_double3 Up = {0, 1, 0};
static const simd_double3 Forward = {0, 0, 1};

static simd_float3 Float3(simd_double3 value) {
    return (simd_float3){value.x, value.y, value.z};
}

static simd_double3 Double3(simd_float3 value) {
    return (simd_double3){value.x, value.y, value.z};
}

static simd_double4x4 MatrixAt(const void *bytes, uint16_t joint) {
    simd_double4x4 matrix;
    memcpy(&matrix, (const uint8_t *)bytes + joint * sizeof(matrix), sizeof(matrix));
    return matrix;
}

static simd_double3x3 Basis(simd_double4x4 matrix) {
    return (simd_double3x3){{matrix.columns[0].xyz, matrix.columns[1].xyz, matrix.columns[2].xyz}};
}

static simd_double4x4 Transform(simd_double3x3 basis, simd_double3 position) {
    return (simd_double4x4){{
        simd_make_double4(basis.columns[0], 0), simd_make_double4(basis.columns[1], 0),
        simd_make_double4(basis.columns[2], 0), simd_make_double4(position, 1),
    }};
}

static simd_double3 Position(const void *bindWorld, int16_t joint) {
    return MatrixAt(bindWorld, joint).columns[3].xyz;
}

static bool Rigid(simd_double4x4 matrix) {
    const simd_double3 x = matrix.columns[0].xyz;
    const simd_double3 y = matrix.columns[1].xyz;
    const simd_double3 z = matrix.columns[2].xyz;
    const simd_double4 position = matrix.columns[3];
    return fabs(simd_length_squared(x) - 1) < .00004 &&
        fabs(simd_length_squared(y) - 1) < .00004 &&
        fabs(simd_dot(x, y)) < .00002 &&
        simd_distance_squared(simd_cross(x, y), z) < .000000001 &&
        isfinite(position.x) && isfinite(position.y) && isfinite(position.z) &&
        fabs(matrix.columns[0].w) < 1e-8 && fabs(matrix.columns[1].w) < 1e-8 &&
        fabs(matrix.columns[2].w) < 1e-8 && fabs(position.w - 1) < 1e-8;
}

static bool IsAncestor(const int16_t *parents, int16_t ancestor, int16_t joint) {
    for (joint = parents[joint]; joint >= 0; joint = parents[joint])
        if (joint == ancestor) return true;
    return false;
}

bool LocomotionHumanoidInitialize(LocomotionHumanoid *humanoid, LocomotionHumanoidJoints joints,
                                  const void *bindWorld, const int16_t *parents,
                                  uint16_t jointCount, float floorY) {
    if (!humanoid || !bindWorld || !parents || !jointCount || jointCount > INT16_MAX ||
        !isfinite(floorY) || joints.hips != 0 || parents[0] != -1) return false;
    for (uint16_t joint = 0; joint < jointCount; ++joint) {
        if (joint > 0 && (parents[joint] < 0 || parents[joint] >= joint)) return false;
        if (!Rigid(MatrixAt(bindWorld, joint))) return false;
    }
    const int16_t mapped[] = {
        joints.hips, joints.spine, joints.chest, joints.head,
        joints.upperLeg[0], joints.lowerLeg[0], joints.foot[0], joints.toe[0],
        joints.upperArm[0], joints.lowerArm[0],
        joints.upperLeg[1], joints.lowerLeg[1], joints.foot[1], joints.toe[1],
        joints.upperArm[1], joints.lowerArm[1],
    };
    for (size_t i = 0; i < sizeof(mapped) / sizeof(mapped[0]); ++i) {
        if (mapped[i] < 0 || mapped[i] >= jointCount) return false;
        for (size_t j = 0; j < i; ++j)
            if (mapped[i] == mapped[j]) return false;
    }
    if (!IsAncestor(parents, joints.hips, joints.spine) ||
        !IsAncestor(parents, joints.spine, joints.chest) ||
        !IsAncestor(parents, joints.chest, joints.head)) return false;

    LocomotionBipedConfig config = LocomotionBipedDefaults();
    const simd_double3 pelvis = Position(bindWorld, joints.hips) - Up * floorY;
    config.pelvisPivot = Float3(pelvis);
    config.pelvisYaw = .070f;
    float legLength = 0;
    for (int side = 0; side < LocomotionBipedFeet; ++side) {
        if (parents[joints.upperLeg[side]] != joints.hips ||
            parents[joints.lowerLeg[side]] != joints.upperLeg[side] ||
            parents[joints.foot[side]] != joints.lowerLeg[side] ||
            parents[joints.toe[side]] != joints.foot[side] ||
            parents[joints.lowerArm[side]] != joints.upperArm[side] ||
            !IsAncestor(parents, joints.chest, joints.upperArm[side])) return false;

        const double sign = side == 0 ? 1 : -1;
        const simd_double3 hip = Position(bindWorld, joints.upperLeg[side]) - Up * floorY;
        const simd_double3 knee = Position(bindWorld, joints.lowerLeg[side]) - Up * floorY;
        const simd_double3 ankle = Position(bindWorld, joints.foot[side]) - Up * floorY;
        const simd_double3 toe = Position(bindWorld, joints.toe[side]) - Up * floorY;
        const simd_double3 arm = Position(bindWorld, joints.lowerArm[side]) -
                                 Position(bindWorld, joints.upperArm[side]);
        const float upper = (float)simd_distance(hip, knee), lower = (float)simd_distance(knee, ankle);
        const double footLength = toe.z - ankle.z;
        if (!(hip.x * sign > 0 && hip.y > knee.y && knee.y > ankle.y && ankle.y > 0 &&
              upper > .05f && lower > .05f && footLength > .03 &&
              arm.x * sign > .05 && hypot(arm.y, arm.z) < fabs(arm.x) * .2)) return false;

        // The toe joint locates the forefoot. The heel lies behind the ankle;
        // both pivots sit on the calibrated shoe plane.
        const simd_double3 heel = {ankle.x, 0, ankle.z - .40 * footLength};
        const simd_double3 ball = {toe.x, 0, toe.z};
        const simd_double3 sole = (heel + ball) * .5;
        config.legs[side] = (LocomotionBipedLeg){
            .hip = Float3(hip), .sole = Float3(sole),
            .ankleFromSole = Float3(ankle - sole),
            .bend = Float3(simd_normalize(Forward + AxisX * (.05 * sign))),
            .heel = Float3(heel - sole), .ball = Float3(ball - sole),
            .upperLength = upper, .lowerLength = lower,
        };
        legLength += (upper + lower) * .5f;
    }
    config.strideLength = 1.52f * legLength;
    *humanoid = (LocomotionHumanoid){.config = config, .joints = joints,
                                     .jointCount = jointCount, .floorY = floorY};
    return true;
}

// MARK: - Pose composition

static simd_double3x3 Rotation(double angle, simd_double3 axis) {
    return simd_matrix3x3(simd_quaternion(angle, axis));
}

static simd_double3x3 LimbFrame(simd_double3 bone, simd_double3 hinge) {
    const simd_double3 axis = simd_normalize(bone);
    const simd_double3 forward = simd_normalize(simd_cross(hinge, axis));
    return (simd_double3x3){{simd_cross(axis, forward), axis, forward}};
}

static void LegPose(const LocomotionHumanoid *humanoid, const void *bindWorld,
                    const LocomotionBiped *state, const LocomotionBipedPose *pose,
                    simd_double3x3 modelFromWorld, int side, simd_double4x4 result[3]) {
    const LocomotionHumanoidJoints joints = humanoid->joints;
    const int16_t chain[] = {joints.upperLeg[side], joints.lowerLeg[side], joints.foot[side]};
    const LocomotionLegPose leg = pose->legs[side];
    const simd_double3 root = Double3(state->position);
    const simd_double3 points[] = {
        simd_mul(modelFromWorld, Double3(leg.hip) - root),
        simd_mul(modelFromWorld, Double3(leg.knee) - root),
        simd_mul(modelFromWorld, Double3(leg.foot) - root),
    };
    const simd_double3 bind[] = {
        Position(bindWorld, chain[0]), Position(bindWorld, chain[1]), Position(bindWorld, chain[2]),
    };
    const simd_double3 bindHinge = simd_cross(bind[2] - bind[0],
                                             Double3(humanoid->config.legs[side].bend));
    const simd_double3 legAxis = points[2] - points[0];
    const simd_double3 normal = simd_mul(modelFromWorld, Double3(pose->soles[side].normal));
    const simd_double3 forward = simd_mul(modelFromWorld, Double3(pose->soles[side].forward));
    simd_double3 hinge = simd_cross(legAxis, points[1] - points[0]);
    if (simd_length_squared(hinge) < 1e-10)
        hinge = simd_cross(legAxis, forward);
    for (int link = 0; link < 2; ++link) {
        const simd_double3x3 relaxed = LimbFrame(bind[link + 1] - bind[link], bindHinge);
        const simd_double3x3 solved = LimbFrame(points[link + 1] - points[link], hinge);
        const simd_double3x3 change = simd_mul(solved, simd_transpose(relaxed));
        result[link] = Transform(simd_mul(change, Basis(MatrixAt(bindWorld, chain[link]))), points[link]);
    }
    const simd_double3 soleLateral = simd_normalize(simd_cross(normal, forward));
    const simd_double3 soleUp = simd_normalize(normal);
    const simd_double3x3 soleBasis = {{soleLateral, soleUp, simd_cross(soleLateral, soleUp)}};
    result[2] = Transform(simd_mul(soleBasis, Basis(MatrixAt(bindWorld, chain[2]))), points[2]);
}

// Build the moving torso and arms in model space before fitting the legs.
// Neither hand follows a corrected ankle or a terrain-dependent knee angle.
typedef struct {
    simd_double3x3 spine, chest;
    double pitch, drop, flex, swing, gaze;
} BodyPose;

static BodyPose WalkingPose(const LocomotionHumanoidMotion *controller, const LocomotionBipedPose *pose,
                            simd_double3x3 modelFromWorld) {
    const LocomotionBiped *state = &controller->gait;
    const simd_double3 velocity = simd_mul(modelFromWorld, Double3(state->velocity));
    const double motion = fmin(1.25, simd_length(velocity) / 1.05);
    const double breath = sin(Turn * .25 * controller->breathingSeconds) * (.009 - .006 * motion);
    // Apply the push and braking reaction only above the hips. Direction
    // belongs to the last approach, even if the actor has already stopped.
    const float *weights = controller->weights;
    const double step = controller->stepPhase, accent = 4 * step * (1 - step);
    const double drive = (.07 + .05 * accent) * weights[LocomotionStarting] -
                         .085 * weights[LocomotionBraking];
    const simd_float2 direction = controller->direction;
    const simd_double3 reaction = simd_mul(modelFromWorld, (simd_double3){direction.x, 0, direction.y}) * drive;
    const double turn = controller->turn, pivot = weights[LocomotionTurning];
    // Flex slightly under load and straighten as the body crosses stance.
    const double load = 2 * state->strideSwing * state->strideSwing - .8 * motion * motion;
    const double lean = pose->trunkLean + .026 * load + .055 * fmax(0, velocity.z - 1.05) + reaction.z;
    const double bank = -.024 * fmax(-1.5, fmin(1.5, velocity.x)) + .46 * state->lateralShift - reaction.x;
    // The eyes lead the shoulders through a turn. In a straight walk the
    // shoulders counter-rotate against the pelvis with each step.
    const double twist = -.088 * state->strideSwing - pose->pelvisYaw;
    enum { Bank, SpineYaw, ChestYaw, HeadYaw, Channels };
    float angles[Channels] = {bank, .45 * twist, .55 * twist, 0};
    // A turn is an independent layer while walking or pivoting in place.
    // The mask distributes the lead across the spine, chest and level head.
    static const float mask[Channels] = {1, .45f, .55f, 1};
    const float lead[Channels] = {-.055 * turn * motion, .14 * turn, .14 * turn, .28 * turn};
    LocomotionBlendLayer(angles, lead, mask, Channels, 1, LocomotionAdditive);
    return (BodyPose){
        .spine = simd_mul(Rotation(angles[Bank], Forward),
            simd_mul(Rotation(angles[SpineYaw], Up), Rotation(lean + breath, AxisX))),
        .chest = simd_mul(Rotation(angles[ChestYaw], Up), Rotation(-.45 * lean, AxisX)),
        .pitch = .035 - .008 * motion,
        .drop = 1.425 - .046 * motion - .075 * pivot,
        .flex = -.25 - .15 * motion - .10 * pivot,
        .swing = state->strideSwing + .32 * pivot * turn * (.5 + .5 * accent),
        .gaze = angles[HeadYaw],
    };
}

bool LocomotionHumanoidEvaluate(const LocomotionHumanoid *humanoid, const void *bindWorld,
                                const int16_t *parents, const LocomotionHumanoidMotion *motion,
                                void *posedWorld) {
    if (!humanoid || !humanoid->jointCount || !bindWorld || !parents || !motion ||
        !posedWorld || bindWorld == posedWorld || !isfinite(motion->breathingSeconds)) return false;
    const LocomotionBiped *state = &motion->gait;
    const LocomotionBipedPose pose = LocomotionBipedEvaluate(state, &humanoid->config);
    if (!pose.valid) return false;

    const LocomotionHumanoidJoints joints = humanoid->joints;
    const simd_double3x3 modelFromWorld = Rotation(-state->yaw, Up);
    const simd_double3 pelvisOffset = simd_mul(modelFromWorld, Double3(pose.pelvisOffset));
    const BodyPose body = WalkingPose(motion, &pose, modelFromWorld);
    simd_double4x4 legs[LocomotionBipedFeet][3];
    for (int side = 0; side < LocomotionBipedFeet; ++side)
        LegPose(humanoid, bindWorld, state, &pose, modelFromWorld, side, legs[side]);

    for (uint16_t joint = 0; joint < humanoid->jointCount; ++joint) {
        const simd_double4x4 bind = MatrixAt(bindWorld, joint);
        const simd_double3x3 bindBasis = Basis(bind);
        simd_double3x3 basis;
        simd_double3 position;
        const int16_t parent = parents[joint];
        if (parent < 0) {
            basis = simd_mul(Rotation(pose.pelvisYaw, Up), bindBasis);
            position = bind.columns[3].xyz - Up * humanoid->floorY + pelvisOffset;
        } else {
            const simd_double4x4 bindParent = MatrixAt(bindWorld, parent);
            const simd_double4x4 posedParent = MatrixAt(posedWorld, parent);
            const simd_double3x3 parentChange = simd_mul(Basis(posedParent), simd_transpose(Basis(bindParent)));
            basis = simd_mul(parentChange, bindBasis);
            position = posedParent.columns[3].xyz +
                simd_mul(parentChange, bind.columns[3].xyz - bindParent.columns[3].xyz);
        }
        if (joint == joints.spine) basis = simd_mul(body.spine, basis);
        if (joint == joints.chest) basis = simd_mul(body.chest, basis);
        if (joint == joints.head) basis = simd_mul(Rotation(body.gaze, Up), bindBasis);

        simd_double4x4 model = Transform(basis, position);
        for (int side = 0; side < LocomotionBipedFeet; ++side) {
            const double sign = side == 0 ? 1 : -1;
            const double wave = sign * body.swing;
            const double armPitch = body.pitch - .29 * wave;
            const double armDrop = -sign * (body.drop + .068 * wave);
            if (joint == joints.upperArm[side]) {
                const simd_double3x3 swing = simd_mul(Rotation(armPitch, AxisX), Rotation(armDrop, Forward));
                model = Transform(simd_mul(basis, simd_mul(simd_transpose(bindBasis),
                                  simd_mul(swing, bindBasis))), position);
            }
            if (joint == joints.lowerArm[side]) {
                const double flex = body.flex - .104 * wave;
                const simd_double3 axis = simd_mul(Rotation(-armDrop, Forward), AxisX);
                const simd_double3x3 elbow = simd_mul(Rotation(flex, axis), bindBasis);
                model = Transform(simd_mul(basis, simd_mul(simd_transpose(bindBasis), elbow)), position);
            }
            if (joint == joints.upperLeg[side]) model = legs[side][0];
            if (joint == joints.lowerLeg[side]) model = legs[side][1];
            if (joint == joints.foot[side]) model = legs[side][2];
        }
        memcpy((uint8_t *)posedWorld + joint * sizeof(model), &model, sizeof(model));
    }
    return true;
}
