#include "../Locomotion.h"
#include <math.h>

// MARK: - Animation timing

float LocomotionPlaybackRate(float speed, float scale, float referenceSpeed) {
    return fabsf(speed) / (scale * referenceSpeed);
}

// MARK: - Waypoints

LocomotionStep LocomotionAdvanceWaypoint(simd_float3 *position, simd_float3 target,
                                         float speed, float snapDistance, float *remaining) {
    simd_float3 delta = target - *position;
    float distance = simd_length(delta);
    if (distance <= snapDistance) {
        *position = target;
        return (LocomotionStep){0, true};
    }
    if (*remaining <= 0 || speed <= 0) return (LocomotionStep){0, false};
    float duration = distance / speed;
    float spent = fminf(*remaining, duration);
    bool arrived = *remaining >= duration;
    if (arrived) *position = target;
    else *position += delta * (spent / duration);
    *remaining -= spent;
    return (LocomotionStep){spent, arrived};
}

// MARK: - Paired foot gait

static const simd_float3 Up = {0, 1, 0};
static const simd_float3 Ground = {1, 0, 1};

static const float Pi = 3.14159265358979323846f;

static float HeadingDelta(float target, float current) {
    return remainderf(target - current, 2 * Pi);
}

static float KneeAlong(float upper, float lower, float reach) {
    return (upper * upper - lower * lower + reach * reach) / (2 * reach);
}

static float KneeBend(float upper, float along) {
    return sqrtf(fmaxf(0, upper * upper - along * along));
}

static void SetStance(LocomotionGait *gait, const LocomotionGaitConfig *config, simd_float3 position, float yaw) {
    *gait = (LocomotionGait){.initialized = true, .position = position, .yaw = yaw};
    simd_quatf heading = simd_quaternion(yaw, Up);
    for (int i = 0; i < config->legCount; ++i)
        gait->feet[i].planted = position + simd_act(heading, config->stance[i]);
}

static void LiftPair(LocomotionGait *gait, const LocomotionGaitConfig *config, int pair, float yawRate) {
    // Project the body travel through the swing and keep landing contacts inside its footprint.
    const simd_float3 lead = gait->velocity * config->swingDuration;
    const float turn = fmaxf(-config->turnLeadLimit, fminf(config->turnLeadLimit, yawRate * config->swingDuration));
    const simd_quatf heading = simd_quaternion(gait->yaw + turn, Up);
    for (int i = pair * 2; i < pair * 2 + 2; ++i) {
        simd_float3 offset = simd_act(heading, config->stance[i]) + lead;
        gait->feet[i].landing = gait->position + offset / fmaxf(1, simd_length(offset) / config->landingRadius);
    }
    gait->pair = pair;
    gait->nextPair = (pair + 1) % (config->legCount / 2);
    gait->swing = 0;
    gait->stepping = true;
}

static void AdvanceFeet(LocomotionGait *gait, const LocomotionGaitConfig *config, simd_quatf heading, float yawRate, float dt) {
    if (gait->stepping) {
        gait->swing += dt / config->swingDuration;
        if (gait->swing < 1) return;
        for (int i = gait->pair * 2; i < gait->pair * 2 + 2; ++i)
            gait->feet[i].planted = gait->feet[i].landing;
        gait->stepping = false;
    }
    const int pairs = config->legCount / 2;
    for (int offset = 0; offset < pairs; ++offset) {
        const int pair = (gait->nextPair + offset) % pairs;
        for (int i = pair * 2; i < pair * 2 + 2; ++i) {
            const simd_float3 rest = gait->position + simd_act(heading, config->stance[i]);
            if (simd_distance_squared(gait->feet[i].planted, rest) > config->stepTrigger * config->stepTrigger) {
                LiftPair(gait, config, pair, yawRate);
                return;
            }
        }
    }
}

static simd_float3 FootTarget(const LocomotionGait *gait, const LocomotionGaitConfig *config, int leg) {
    const LocomotionFoot foot = gait->feet[leg];
    if (!gait->stepping || gait->pair != leg / 2) return foot.planted;
    const float t = gait->swing;
    const float ease = t * t * (3 - 2 * t);
    return simd_mix(foot.planted, foot.landing, ease) + Up * (config->swingHeight * sinf(Pi * t));
}

// The law of cosines places the knee on the intersection of two spheres.
// An outward, upward pole chooses the intersection that gives each leg its arch.
static LocomotionLegPose SolveLeg(const LocomotionGaitConfig *config, simd_float3 chassis, simd_float3 stance, simd_float3 target) {
    const simd_float3 hip = chassis + stance * config->hipScale;
    simd_float3 delta = target - hip;
    const float maxReach = config->upperLength + config->lowerLength - .001f;
    if (simd_length_squared(delta) > maxReach * maxReach) {
        // A sharp change of heading can overextend a planted leg during its
        // partner's swing. Pull in the foot on the contact plane.
        const simd_float3 level = delta * Ground;
        const float span = sqrtf(maxReach * maxReach - delta.y * delta.y);
        delta += simd_normalize(level) * span - level;
    }
    const float reach = simd_length(delta);
    const simd_float3 axis = delta / reach;
    const float along = KneeAlong(config->upperLength, config->lowerLength, reach);
    const float bend = KneeBend(config->upperLength, along);
    const simd_float3 pole = {stance.x, config->kneeHeight, stance.z * config->kneeDepthScale};
    // The leg axis points down and the pole points out and up. Use a plane normal
    // built from the horizontal splay so the bend remains defined even at full reach.
    const simd_float3 span = simd_cross(Up, stance);
    const simd_float3 normal = simd_cross(axis, pole);
    const simd_float3 bendAxis = simd_normalize(simd_cross(
        simd_length_squared(normal) > .0001f ? normal : -span, axis));
    return (LocomotionLegPose){
        .hip = hip, .knee = hip + axis * along + bendAxis * bend, .foot = hip + delta,
    };
}

LocomotionPose LocomotionGaitUpdate(LocomotionGait *gait, const LocomotionGaitConfig *config,
                                    simd_float3 position, float yaw, bool crouch, float dt) {
    if (!config->stance || config->legCount < 2 || config->legCount > LocomotionMaxLegs ||
        config->legCount % 2 != 0 || config->swingDuration <= 0 || config->landingRadius <= 0)
        return (LocomotionPose){0};
    const simd_float3 travel = position - gait->position;
    const bool reset = !gait->initialized || simd_length_squared(travel) > config->resetDistance * config->resetDistance;
    if (reset) SetStance(gait, config, position, yaw);
    dt = fmaxf(0, fminf(dt, config->maximumDelta));
    float yawRate = 0;
    if (!reset && dt > 0) {
        gait->velocity = simd_mix(gait->velocity, travel / dt, 1 - expf(-dt * config->velocityResponse));
        const float turn = HeadingDelta(yaw, gait->yaw) * (1 - expf(-dt * config->headingResponse));
        gait->yaw = HeadingDelta(gait->yaw + turn, 0);
        yawRate = turn / dt;
    }
    gait->position = position;
    gait->crouch = simd_mix(gait->crouch, crouch ? 1.f : 0.f, 1 - expf(-dt * config->crouchResponse));
    const simd_quatf heading = simd_quaternion(gait->yaw, Up);
    AdvanceFeet(gait, config, heading, yawRate, dt);

    const float bounce = gait->stepping ? config->bounceHeight * sinf(Pi * gait->swing) : 0;
    LocomotionPose pose = {
        .yaw = gait->yaw,
        .chassis = config->chassis + Up * bounce + config->crouchOffset * gait->crouch,
    };
    const simd_quatf inverse = simd_inverse(heading);
    for (int i = 0; i < config->legCount; ++i) {
        const simd_float3 target = simd_act(inverse, FootTarget(gait, config, i) - position);
        pose.legs[i] = SolveLeg(config, pose.chassis, config->stance[i], target);
    }
    return pose;
}

// MARK: - Two-link leg

static float Clamp(float value, float low, float high) {
    return fminf(high, fmaxf(low, value));
}

static simd_float3 Orthogonal(simd_float3 vector, simd_float3 axis) {
    return vector - axis * simd_dot(vector, axis);
}

LocomotionLegSolution LocomotionSolveLeg(simd_float3 hip, simd_float3 target,
                                        float upperLength, float lowerLength,
                                        simd_float3 bend, simd_float3 previousBend) {
    if (!(upperLength > 0) || !(lowerLength > 0) || !isfinite(upperLength + lowerLength))
        return (LocomotionLegSolution){.pose = {hip, hip, hip}};
    const simd_float3 delta = target - hip;
    const float distance = simd_length(delta);
    if (!isfinite(distance)) return (LocomotionLegSolution){.pose = {hip, hip, hip}};
    const float minimum = fabsf(upperLength - lowerLength);
    const float maximum = upperLength + lowerLength;
    const simd_float3 axis = distance > 0 ? delta / distance : -Up;
    const float reach = Clamp(distance, minimum, maximum);
    simd_float3 pole = Orthogonal(bend, axis);
    if (simd_length_squared(pole) < .000001f) pole = Orthogonal(previousBend, axis);
    if (simd_length_squared(pole) < .000001f) {
        const simd_float3 fallback = fabsf(axis.y) < .8f ? Up : (simd_float3){0, 0, 1};
        pole = Orthogonal(fallback, axis);
    }
    pole = simd_normalize(pole);
    const float along = reach > 0 ? KneeAlong(upperLength, lowerLength, reach) : 0;
    return (LocomotionLegSolution){
        .pose = {hip, hip + axis * along + pole * KneeBend(upperLength, along), hip + axis * reach},
        .bend = pole,
        .reached = distance >= minimum - .00001f && distance <= maximum + .00001f,
    };
}

// MARK: - Biped foot gait

static const simd_float3 Forward = {0, 0, 1};
// One step runs from the preceding load response to the next. Both
// feet roll in contact between heel strike and the opposite toe-off.
const float LocomotionHeelStrike = .86f;
static const float HeelPitch = -.29f;
static const float RiseWindow = .32f;
static const float MaxRelease = .86f;

LocomotionBipedConfig LocomotionBipedDefaults(void) {
    return (LocomotionBipedConfig){
        .strideLength = .84f, .stanceFraction = .60f, .swingDuration = .23f, .swingHeight = .065f,
        .stepTrigger = .075f, .settleDistance = .035f, .turnTrigger = .36f, .turnSettle = .14f,
        .turnLeadLimit = .45f, .resetDistance = 1.5f, .maximumDelta = .25f, .maxStepHeight = .22f,
        .pelvisDrop = .15f, .pelvisRise = .035f, .pelvisSway = .025f, .pelvisBob = .022f,
    };
}

static float Smooth(float value) {
    return value * value * (3 - 2 * value);
}

static simd_float3 SoleOffset(LocomotionSole sole, simd_float3 offset) {
    return simd_cross(sole.normal, sole.forward) * offset.x +
        sole.normal * offset.y + sole.forward * offset.z;
}

static bool SupportPoint(const LocomotionBipedInput *input, simd_float3 candidate, float yaw,
                         LocomotionSupport *support) {
    *support = (LocomotionSupport){
        .point = {candidate.x, input->position.y, candidate.z}, .normal = Up, .id = input->supportID,
    };
    if (input->query && !input->query(input->context, candidate, yaw, input->supportID, support)) return false;
    const float length = simd_length(support->normal);
    if (support->id != input->supportID || !(length > 0) || !isfinite(length) ||
        !isfinite(simd_length_squared(support->point))) return false;
    support->normal /= length;
    return support->normal.y >= .75f;
}

static bool BipedSupport(const LocomotionBipedInput *input, const LocomotionBipedConfig *config,
                         int foot, simd_float3 candidate, float yaw, LocomotionSole *sole) {
    const LocomotionBipedLeg leg = config->legs[foot];
    const simd_quatf heading = simd_quaternion(yaw, Up);
    // Leave room behind the heel for the tilted boot and lower leg when
    // descending past a riser. Keep the actual roll pivot on the shoe.
    simd_float3 rear = leg.heel, front = leg.ball;
    // The top of the toe cap sweeps past the tip on push-off. Reserve
    // half the ankle height projected through the greatest release angle.
    front.z += .5f * leg.ankleFromSole.y * sinf(MaxRelease);
    rear.z -= leg.ankleFromSole.y * tanf(-HeelPitch) + .01f;
    LocomotionSupport heel, ball;
    if (!SupportPoint(input, candidate + simd_act(heading, rear), yaw, &heel) ||
        !SupportPoint(input, candidate + simd_act(heading, front), yaw, &ball)) return false;
    simd_float3 normal = simd_normalize(heel.normal + ball.normal);
    if (simd_dot(heel.normal, ball.normal) < .94f) return false;
    const float mismatch = simd_dot(ball.point - heel.point, normal) - (front.y - rear.y);
    if (fabsf(mismatch) > .035f || simd_dot(heel.normal,ball.normal) < .9999f) {
        // Locate the edge only when the probes disagree. Moving a fixed
        // half-shoe here would overshoot a break that only grazes a toe.
        simd_float3 a = heel.point, b = ball.point;
        const bool sameSlope = simd_dot(heel.normal,ball.normal) >= .9999f;
        for (int j=0; j<4; ++j) {
            LocomotionSupport sample;
            if (!SupportPoint(input,.5f * (a + b),yaw,&sample)) return false;
            const bool onRear = sameSlope ?
                fabsf(simd_dot(sample.point - heel.point,heel.normal)) <
                fabsf(simd_dot(sample.point - ball.point,ball.normal)) :
                simd_dot(sample.normal,heel.normal) > simd_dot(sample.normal,ball.normal);
            if (onRear) a = sample.point;
            else b = sample.point;
        }
        const simd_float3 behind = (a - ball.point) * Ground, ahead = (b - heel.point) * Ground;
        const simd_float3 shift = simd_length_squared(behind) < simd_length_squared(ahead) ? behind : ahead;
        if (!SupportPoint(input, heel.point + shift, yaw, &heel) ||
            !SupportPoint(input, ball.point + shift, yaw, &ball)) return false;
        normal = simd_normalize(heel.normal + ball.normal);
        if (simd_dot(heel.normal, ball.normal) < .94f ||
            fabsf(simd_dot(ball.point - heel.point, normal) - (front.y - rear.y)) > .035f) return false;
    }
    LocomotionSole frame = {
        .normal = normal,
        .forward = simd_normalize(Orthogonal(simd_act(heading, Forward), normal)),
        .planted = true,
    };
    frame.position = (heel.point - SoleOffset(frame, rear) +
                      ball.point - SoleOffset(frame, front)) * .5f;
    if (fabsf(frame.position.y - candidate.y) > config->maxStepHeight) return false;
    *sole = frame;
    return true;
}

static void ResetBiped(LocomotionBiped *state, const LocomotionBipedConfig *config,
                       const LocomotionBipedInput *input) {
    const uint64_t sequence = state->contactSequence;
    const uint8_t next = state->nextFoot;
    *state = (LocomotionBiped){
        .position = input->position, .yaw = input->yaw, .supportID = input->supportID,
        .initialized = true, .contactSequence = sequence, .nextFoot = next,
        .leftLoad = .5f, .supportHeight = input->position.y,
    };
    const simd_quatf heading = simd_quaternion(input->yaw, Up);
    for (int i = 0; i < LocomotionBipedFeet; ++i) {
        LocomotionBipedFoot *foot = &state->feet[i];
        const simd_float3 neutral = input->position + simd_act(heading, config->legs[i].sole);
        foot->sole = (LocomotionSole){.position = neutral, .normal = Up, .forward = simd_act(heading, Forward)};
        if (!BipedSupport(input, config, i, neutral, input->yaw, &foot->sole)) state->miss = true;
        foot->bend = simd_act(heading, config->legs[i].bend);
    }
}

// A stride is two complete steps, including the time on both feet.
// At very low speed corrective steps still finish in bounded time.
static float StepDuration(const LocomotionBipedConfig *config, float speed, float yawRate) {
    if (speed <= .1f) return config->swingDuration;
    const float straight = fminf(.5f * config->strideLength / speed,config->swingDuration * 2.9f);
    // Let each foot face into a bend before the hips overtake it.
    const float turn = straight * yawRate / fmaxf(.1f,config->turnLeadLimit);
    return fmaxf(config->swingDuration * .75f,straight / sqrtf(1 + turn * turn));
}

static bool PlanBipedLanding(LocomotionBiped *state, const LocomotionBipedConfig *config,
                             const LocomotionBipedInput *input, int foot, float duration, float yawRate) {
    const LocomotionBipedLeg leg = config->legs[foot];
    const float angle = Clamp(yawRate * duration, -config->turnLeadLimit, config->turnLeadLimit);
    const float yaw = state->yaw + angle;
    const simd_quatf heading = simd_quaternion(yaw, Up);
    const simd_quatf inverse = simd_inverse(heading);
    const simd_float3 velocity = state->speed > .06f ? state->velocity : (simd_float3){0};
    const simd_float3 predicted = state->position + velocity * duration;
    // Place the next shoe half a step beyond the root at heel strike.
    // The following toe-off occurs after the root passes between contacts.
    const float step = state->stepping ? state->stepDuration : duration;
    const float leadTime = .5f * StepDuration(config,state->speed,yawRate) - step * (1 - LocomotionHeelStrike);
    simd_float3 lead = velocity * leadTime;
    if (fabsf(yawRate) > .01f && state->speed > .1f) {
        // Integrate forward velocity along the turn through mid-stance.
        const float h = duration + leadTime;
        const float a = yawRate * h * .5f;
        lead = simd_act(simd_quaternion(a,Up),velocity) * (h * sinf(a)/a) - velocity * duration;
    }
    simd_float3 local = leg.sole + simd_act(inverse, lead);
    const float reach = leg.upperLength + leg.lowerLength - .005f;
    const simd_float3 neutralAnkle = leg.sole + leg.ankleFromSole;
    const float height = fmaxf(0, leg.hip.y - neutralAnkle.y - config->pelvisDrop);
    const float radius = sqrtf(fmaxf(0, reach * reach - height * height));
    const simd_float3 hipOffset = (leg.hip - leg.ankleFromSole) * Ground;
    const simd_float3 extension = local * Ground - hipOffset;
    const float span = simd_length(extension);
    if (span > radius) local += extension * (radius / span - 1);
    if (leg.sole.x > 0) local.x = fmaxf(local.x, leg.sole.x * .5f);
    else if (leg.sole.x < 0) local.x = fminf(local.x, leg.sole.x * .5f);

    LocomotionSole landing;
    const simd_float3 neutral = state->position + simd_act(heading, leg.sole);
    const simd_float3 goal = predicted + simd_act(heading, local);
    while (state->probes < 4) {
        const simd_float3 candidate = state->probes ? simd_mix(neutral, goal, .5f) : goal;
        state->probes += 2;
        if (BipedSupport(input, config, foot, candidate, yaw, &landing)) {
            state->landing = landing;
            return true;
        }
    }
    return false;
}

static float BipedSupportHorizon(const LocomotionBiped *state, const LocomotionBipedConfig *config,
                                 int foot, simd_float3 velocity, simd_quatf heading) {
    const LocomotionBipedLeg leg = config->legs[foot];
    const LocomotionSole sole = state->feet[foot].sole;
    const simd_float3 hip = state->position + simd_act(heading, leg.hip);
    const simd_float3 ankle = sole.position + SoleOffset(sole, leg.ankleFromSole);
    const simd_float3 span = (hip - ankle) * Ground;
    const float reach = leg.upperLength + leg.lowerLength - .012f;
    const float height = fmaxf(0, hip.y - ankle.y - config->pelvisDrop);
    const simd_float3 direction = velocity / state->speed;
    const float along = simd_dot(span, direction);
    const float crossSquared = simd_length_squared(Orthogonal(span, direction));
    const float alongReach = sqrtf(fmaxf(0, reach * reach - height * height - crossSquared));
    return (alongReach - along) / state->speed;
}

// The contact of a curved shoe moves along its underside as it rolls.
// Hold the active vertex at its ground projection. With no calibration
// the two supplied endpoints define a flat sole.
static simd_float3 PivotOffset(const LocomotionBipedLeg *leg, simd_float2 vertical) {
    if (leg->outsole[0].x >= leg->outsole[LocomotionOutsolePoints-1].x)
        return vertical.x < 0 ? leg->ball : leg->heel;
    simd_float2 point = leg->outsole[0];
    float lowest = simd_dot(vertical,point);
    for (int j=1; j<LocomotionOutsolePoints; ++j) {
        const float h = simd_dot(vertical,leg->outsole[j]);
        if (h < lowest) {
            lowest = h;
            point = leg->outsole[j];
        }
    }
    return (simd_float3){0,point.y,point.x};
}

static LocomotionSole PivotSole(LocomotionSole sole, const LocomotionBipedLeg *leg, float angle) {
    if (fabsf(angle) < .00001f) return sole;
    const float s = sinf(angle), c = cosf(angle);
    const simd_float3 pivot = PivotOffset(leg,(simd_float2){-s,c});
    const simd_float3 up = sole.normal, forward = sole.forward;
    sole.normal = c * up + s * forward;
    sole.forward = c * forward - s * up;
    sole.position += up * (s * pivot.z - c * pivot.y) + forward * ((1 - c) * pivot.z - s * pivot.y);
    sole.planted = false;
    sole.pivot = angle > 0 ? LocomotionToePivot : LocomotionHeelPivot;
    return sole;
}

// The rear heel starts rising in terminal stance, even while the other
// foot is airborne. Continue through double support without changing pivots.
static float StanceRoll(const LocomotionBiped *state, float phase) {
    if (!state->stepping) return state->pushOff;
    const float u = fmaxf(0,1 - (1 - phase) / state->riseWindow);
    return state->heelRise * u * u;
}

static float ReleaseRoll(const LocomotionBiped *state, float swing) {
    const float end = state->pushOff * (1 + 2 * state->toeEnd / RiseWindow);
    return simd_mix(state->pushOff, fminf(MaxRelease,end), swing / state->toeEnd);
}

// Maximum world elevation of the pelvis relative to its neutral bind height.
// Estimate it at toe-off and again at heel strike to spread lowering across
// the swing instead of forcing the entire descent in the last few frames.
static float ReachHeight(LocomotionBipedLeg leg, LocomotionSole sole, simd_float3 root, simd_quatf heading) {
    const simd_float3 ankle = sole.position + SoleOffset(sole,leg.ankleFromSole);
    const simd_float3 hip = root + simd_act(heading,leg.hip);
    const float span = simd_length_squared((hip - ankle) * Ground);
    const float radius = leg.upperLength + leg.lowerLength - .006f;
    return ankle.y + sqrtf(fmaxf(0,radius*radius-span)) - leg.hip.y;
}

static float StrikePitch(const LocomotionBiped *state) {
    // The approaching foot is already toe-up on an uphill plane.
    return (HeelPitch + .48f * fmaxf(0,state->grade)) * fminf(1, state->heelRise / .36f);
}

static float MidTransfer(const LocomotionBiped *state) {
    return .5f * (1 + state->toeEnd + LocomotionHeelStrike);
}

static float TransferTarget(const LocomotionBiped *state, const LocomotionBipedConfig *config) {
    const int foot = state->swingFoot;
    const LocomotionSole rear = state->feet[1-foot].sole;
    const simd_float3 toe = rear.position + SoleOffset(rear,config->legs[1-foot].ball);
    const simd_float3 heel = state->landing.position + SoleOffset(state->landing,config->legs[foot].heel);
    return simd_dot(.5f * (toe + heel) - state->position,simd_act(simd_quaternion(state->yaw,Up),Forward))
        - config->pelvisPivot.z;
}

static void PlanElevation(LocomotionBiped *state, const LocomotionBipedConfig *config) {
    const int i = state->swingFoot;
    const simd_quatf heading = simd_quaternion(state->yaw,Up);
    const simd_float3 root = state->position;
    const LocomotionBipedLeg leg = config->legs[i];
    const LocomotionSole support = state->feet[1-i].sole;
    const simd_float3 delta = state->landing.position - support.position;
    state->grade = Clamp(delta.y / fmaxf(.25f,simd_length(delta * Ground)), -.32f, .32f);
    if (!state->retargeted) state->liftHeight = state->supportHeight;
    const float forward = state->speed > .1f ? simd_dot(state->velocity,support.forward) : 0;
    const float stride = simd_dot(delta,support.forward);
    // A starting or turning step may have much less travel than a full
    // step. Keep time for heel lift, reducing the angle for that shorter arc.
    const float relative = Clamp(state->stepDuration / StepDuration(config,state->speed,0),.36f,1);
    state->riseWindow = RiseWindow / relative;
    state->heelRise = (.50f + .24f * state->grade) * sqrtf(relative) * Clamp(forward / .85f,0,1) *
                      Smooth(Clamp(stride / .48f,0,1));
    const float remaining = fmaxf(0,LocomotionHeelStrike-state->swing);
    const simd_float3 direction = simd_act(heading,Forward);
    const simd_float3 travel = state->speed > .1f ? state->velocity * state->stepDuration : (simd_float3){0};
    const float shift = state->heelRise > 0 ? Clamp(TransferTarget(state,config) -
        simd_dot(travel,direction) * (MidTransfer(state) - state->swing) + .10f * state->grade,-.045f,.045f) : 0;
    const simd_float3 future = root + travel * remaining + direction * shift;
    const LocomotionSole heel = PivotSole(state->landing,&leg,StrikePitch(state));
    const LocomotionBipedLeg rear = config->legs[1-i];
    const LocomotionSole toe = PivotSole(support,&rear,StanceRoll(state,LocomotionHeelStrike));
    state->landHeight = fminf(ReachHeight(leg,heel,future,heading), ReachHeight(rear,toe,future,heading));
}

static bool BipedLanding(LocomotionBiped *state, const LocomotionBipedConfig *config,
                         const LocomotionBipedInput *input, int foot, float duration, float yawRate) {
    state->probes = 0;
    if (!PlanBipedLanding(state, config, input, foot, duration, yawRate)) return false;
    if (foot != state->nextFoot) state->pushOff = 0;
    state->swingFoot = foot;
    state->stepDuration = duration;
    state->stepping = true;
    state->settling = true;
    state->retargeted = false;
    state->touchedDown = false;
    // stanceFraction includes two transfers per stride.
    const float release = state->pushOff > 0 ? .035f / duration : .025f;
    state->toeEnd = Clamp(2 * config->stanceFraction - 1 - (1 - LocomotionHeelStrike), fminf(release,.18f), .18f);
    state->retargetPhase = state->toeEnd;
    state->swing = 0;
    // A shortened or extended tread changes when the hips will cross the
    // support interval. Share this error between step timing and body sway.
    const float forward = simd_dot(state->velocity,simd_act(simd_quaternion(state->yaw,Up),Forward));
    if (forward > .35f && fabsf(yawRate) * duration < .2f) {
        const float period = TransferTarget(state,config) / (forward * MidTransfer(state));
        const float slack = .045f / forward;
        const float error = period - duration;
        state->stepDuration += Clamp(error - Clamp(error,-slack,slack),-.15f*duration,.15f*duration);
    }
    PlanElevation(state, config);
    state->phase = .5f * foot;
    return true;
}

static bool SelectBipedFoot(LocomotionBiped *state, const LocomotionBipedConfig *config,
                            const LocomotionBipedInput *input, simd_float3 velocity, float yawRate) {
    const simd_quatf heading = simd_quaternion(state->yaw, Up);
    const bool walking = state->speed > .1f;
    // From a balanced stop the two feet start abreast. Lift promptly so
    // the stance leg can reach through the first transfer.
    const float enter = !state->settling ? config->stepTrigger : !walking ? config->settleDistance :
        fmaxf(config->stepTrigger, fminf(config->strideLength * config->stanceFraction * .5f, state->speed * .24f));
    const float turn = state->settling && !walking ? config->turnSettle : config->turnTrigger;
    const float duration = StepDuration(config, state->speed, yawRate);
    float error[LocomotionBipedFeet] = {0};
    float reachError[LocomotionBipedFeet] = {0};
    float horizon[LocomotionBipedFeet] = {duration, duration};
    for (int i = 0; i < LocomotionBipedFeet; ++i) {
        if (!state->feet[1 - i].sole.planted) continue;
        const LocomotionSole sole = state->feet[i].sole;
        if (!sole.planted) {
            error[i] = INFINITY;
            continue;
        }
        const LocomotionBipedLeg leg = config->legs[i];
        const simd_float3 neutral = state->position + simd_act(heading, leg.sole);
        simd_float3 displacement = (neutral - sole.position) * Ground;
        if (state->speed > .32f) {
            const simd_float3 direction = velocity / state->speed;
            displacement -= direction * fminf(0, simd_dot(displacement, direction));
        }
        const float distance = simd_length(displacement);
        const float yaw = atan2f(sole.forward.x, sole.forward.z);
        const float twist = fabsf(HeadingDelta(state->yaw, yaw));
        const simd_float3 hip = state->position + simd_act(heading, leg.hip);
        const simd_float3 futureHip = hip + velocity * (duration + 1.f / 60) -
            Up * config->pelvisDrop;
        const simd_float3 ankle = sole.position + SoleOffset(sole, leg.ankleFromSole);
        reachError[i] = simd_distance(futureHip, ankle) / (leg.upperLength + leg.lowerLength - .01f);
        error[i] = fmaxf(distance / enter, twist / turn);
        if (walking) horizon[i] = BipedSupportHorizon(state, config, i, velocity, heading);
    }
    int foot = state->nextFoot;
    if ((!walking && error[1 - foot] > error[foot]) || error[foot] <= 1 ||
        (walking && reachError[1 - foot] > 1 && reachError[1 - foot] > reachError[foot])) foot = 1 - foot;
    // Predict both legs. An extended trailing leg can wait for its normal
    // stride boundary while the other leg has room to carry the swing.
    const bool mustTransfer = walking && reachError[0] > 1 && reachError[1] > 1;
    // When both feet are inside the distance threshold, a reach-driven
    // step must release the more extended leg, never the new support.
    if (mustTransfer && error[0] <= 1 && error[1] <= 1)
        foot = reachError[0] > reachError[1] ? 0 : 1;
    // Finish a push-off before a stop or reversal can select the just
    // landed foot again. Dropping the raised heel would snap the knee.
    if (state->pushOff > 0 && state->feet[1-state->nextFoot].sole.planted) foot = state->nextFoot;
    if (error[foot] <= 1 && !mustTransfer && !(walking && state->pushOff > 0)) {
        if (!walking) state->settling = false;
        state->miss = !(state->feet[0].sole.planted && state->feet[1].sole.planted);
        return false;
    }
    float feasible = Clamp(horizon[1 - foot], fminf(duration, .065f), duration);
    if (walking && !state->settling) {
        // The feet start abreast. A full swing here would keep the stance
        // foot behind for almost twice its ordinary trailing distance.
        const float span = .25f * config->strideLength;
        feasible = fminf(feasible, fmaxf(.08f,(span - enter) / state->speed));
        state->velocity = velocity;
    }
    state->miss = !BipedLanding(state, config, input, foot, feasible, yawRate);
    return !state->miss;
}

static LocomotionSole SwingSole(const LocomotionBiped *state, const LocomotionBipedConfig *config) {
    const LocomotionBipedFoot foot = state->feet[state->swingFoot];
    const LocomotionBipedLeg leg = config->legs[state->swingFoot];
    if (state->swing <= state->toeEnd)
        return PivotSole(foot.sole, &leg, ReleaseRoll(state,state->swing));
    if (state->swing >= LocomotionHeelStrike) {
        const float remaining = (1 - state->swing) / (1 - LocomotionHeelStrike);
        return PivotSole(state->landing,&leg,StrikePitch(state) * remaining);
    }
    const bool continuing = state->retargetPhase > state->toeEnd;
    const LocomotionSole from = continuing ? state->swingOrigin : PivotSole(foot.sole, &leg, ReleaseRoll(state,state->toeEnd));
    const LocomotionSole to = PivotSole(state->landing, &leg, StrikePitch(state));
    const float t = (state->swing - state->retargetPhase) / (LocomotionHeelStrike - state->retargetPhase);
    // Clear the leading edge before moving the toe across it. On descent
    // reverse the sequence so the heel passes the edge before lowering.
    const simd_float3 path = state->landing.position - foot.sole.position;
    const bool plane = simd_dot(foot.sole.normal,state->landing.normal) > .9999f &&
        fabsf(simd_dot(path,foot.sole.normal)) < .002f;
    const float rise = path.y;
    const float ledge = plane ? 0 : Clamp((fabsf(rise) - .025f) / .070f, 0, 1);
    const float hold = .32f * ledge;
    const float ease = Smooth(Clamp((t - (rise > 0 ? hold : 0)) / (1 - hold), 0, 1));
    const float lift = Smooth(Clamp((t - (rise < 0 ? 2 * hold : 0)) / (1 - 2 * hold), 0, 1));
    // Peak clearance early, leaving more time to extend the knee before
    // touch-down. Keep the full clearance arc when crossing a ledge.
    const float u = t + .60f * t * (1 - t) * (1 - ledge);
    const float arc = 4 * u * (1 - u);
    const simd_float3 normal = simd_normalize(simd_mix(from.normal, to.normal, ease));
    const float startYaw = atan2f(from.forward.x, from.forward.z);
    const float endYaw = atan2f(to.forward.x, to.forward.z);
    const simd_float3 heading = simd_act(simd_quaternion(startYaw + HeadingDelta(endYaw, startYaw) * ease, Up), Forward);
    const float clearance = config->swingHeight * (continuing ? .35f : .65f + .35f * ledge);
    const simd_float3 tangent = continuing ? state->swingTangent * (t * (1 - t) * (1 - t)) : (simd_float3){0};
    LocomotionSole sole = {
        .position = simd_mix(from.position, to.position, ease) + tangent + Up * (clearance * arc * arc + rise * (lift - ease)),
        .normal = normal, .forward = simd_normalize(Orthogonal(heading, normal)),
    };
    if (plane) {
        // Carry the angular velocity of the pushing ankle into early swing.
        // On one plane, clearance belongs to the lowest part of the rotating
        // shoe. Interpolating two pitched origins alone adds a second lift.
        const float fade = (1-t)*(1-t);
        const float curl = continuing ? 0 : state->pushOff * 3.8f * t * fade * fade;
        const simd_float3 up = foot.sole.normal;
        const simd_float3 forward = sole.forward;
        sole.forward = forward * cosf(curl) - normal * sinf(curl);
        sole.normal = normal * cosf(curl) + forward * sinf(curl);
        const simd_float2 vertical = {simd_dot(up,sole.forward),simd_dot(up,sole.normal)};
        const simd_float3 low = PivotOffset(&leg,vertical);
        const float gap = simd_dot(up,sole.position - foot.sole.position + SoleOffset(sole,low));
        const float height = .34f * config->swingHeight * arc * arc;
        // A redirected swing starts above the surface with its incoming
        // tangent. Keep that path unless the toe would cross the plane.
        sole.position += up * (continuing ? fmaxf(0,.35f * height - gap) : height - gap);
    }
    return sole;
}

static void RetargetBiped(LocomotionBiped *state, const LocomotionBipedConfig *config,
                          const LocomotionBipedInput *input, float yawRate) {
    if (!state->stepping || state->retargeted || state->swing >= .65f || state->probes >= 4) return;
    const int foot = state->swingFoot;
    const LocomotionSole origin = SwingSole(state, config);
    const float timeLeft = state->stepDuration * (1 - state->swing);
    const bool airborne = state->swing > state->toeEnd;
    // Take the tangent of the actual clearance curve, including ledge timing.
    // Retargeting occurs at most once on a stop or reversal.
    simd_float3 tangent = {0};
    if (airborne) {
        const float phase = state->swing;
        const float delta = fminf(.002f, phase - state->toeEnd);
        state->swing -= delta;
        tangent = (origin.position - SwingSole(state,config).position) / delta;
        state->swing = phase;
    }
    state->retargeted = true;
    if (!PlanBipedLanding(state, config, input, foot, timeLeft, yawRate)) return;
    PlanElevation(state, config);
    if (!airborne) return;
    state->swingOrigin = origin;
    state->swingTangent = tangent * (LocomotionHeelStrike - state->swing);
    state->retargetPhase = state->swing;
}

static void AdvanceBipedSwing(LocomotionBiped *state, const LocomotionBipedConfig *config,
                              float seconds) {
    const int foot = state->swingFoot;
    state->swing += seconds / state->stepDuration;
    if (state->swing >= 1 - .000001f) state->swing = 1;
    state->phase = fmodf(.5f * (foot + state->swing), 1);
    if (!state->touchedDown && state->swing >= LocomotionHeelStrike) {
        const LocomotionBipedPose pose = LocomotionBipedEvaluate(state, config);
        // The calibrated roll places the outsole on the landing plane.
        // Count contact only if the solved ankle actually reached that roll.
        const LocomotionSole expected = SwingSole(state, config);
        if (pose.valid && simd_distance_squared(pose.soles[foot].position,expected.position) < .001f * .001f) {
            ++state->contactSequence;
            state->contactFoot = foot;
            state->touchedDown = true;
        }
    }
    if (state->swing == 1) {
        state->pushOff = StanceRoll(state,state->swing);
        state->feet[foot].sole = state->landing;
        state->feet[foot].sole.planted = state->touchedDown;
        state->stepping = false;
        state->nextFoot = 1 - foot;
    }
}

// The weight-bearing point and the body projection generally differ
// during walking. Move the body through the support interval, rather than
// attaching it to whichever foot currently carries the larger load.
static void AdvanceBalance(LocomotionBiped *state, const LocomotionBipedConfig *config, float dt) {
    const int foot = state->swingFoot;
    const LocomotionSole rear = state->feet[1-foot].sole;
    const float t = state->swing;
    const LocomotionSole front = state->stepping && t > state->toeEnd ? state->landing : state->feet[foot].sole;
    const float k = 1 - expf(-dt * 14);
    if (state->stepping) {
        float load = 0;
        if (state->touchedDown) {
            float u = Clamp((t - LocomotionHeelStrike) / (1 - LocomotionHeelStrike + state->toeEnd),0,1);
            // Shift the transfer towards the higher tread, retaining full
            // single support outside the heel-to-toe overlap.
            u += state->grade * u * (1 - u);
            load = Smooth(u);
        } else if (t <= state->toeEnd) {
            // Complete the previous transfer by the instant of toe-off.
            const float remaining = (state->toeEnd - t) * state->stepDuration;
            const float prior = foot == 0 ? state->leftLoad : 1 - state->leftLoad;
            load = prior * remaining / (remaining + dt);
        }
        state->leftLoad = foot == 0 ? load : 1 - load;
    } else {
        const float target = !front.planted || !rear.planted ? (state->feet[0].sole.planted ? 1 : 0) :
            state->speed > .1f && state->touchedDown ? (foot == 0 ? 1 : 0) : .5f;
        const float rate = dt / .10f;
        state->leftLoad += Clamp(target - state->leftLoad,-rate,rate);
        state->pushOff = fmaxf(0,state->pushOff - dt * 4);
    }
    const float frontLoad = foot == 0 ? state->leftLoad : 1 - state->leftLoad;
    const simd_float3 centre = simd_mix(rear.position, front.position, frontLoad);
    const simd_quatf inverse = simd_quaternion(-state->yaw,Up);
    const simd_float3 offset = simd_act(inverse,centre - state->position);
    const simd_float3 velocity = simd_act(inverse,state->velocity);
    const float width = fmaxf(.04f, fabsf(config->legs[0].sole.x - config->legs[1].sole.x) * .5f);
    const float shift = config->pelvisSway * Clamp(offset.x / width, -1.3f, 1.3f);
    state->lateralShift += (shift - state->lateralShift) * k;
    float forward = .13f * offset.z;
    if (state->stepping && state->heelRise > 0) {
        const float midTime = (MidTransfer(state) - t) * state->stepDuration;
        forward = TransferTarget(state,config) - velocity.z * midTime + .10f * state->grade;
    }
    state->forwardShift += (Clamp(forward,-.045f,.045f) - state->forwardShift) * k;
    const float stride = Clamp(velocity.z / 1.05f,-1.24f,1.24f);
    state->strideSwing += (stride * cosf(2 * Pi * state->phase + .66f) - state->strideSwing) * k;

    // Rise over the supporting leg, then lower to the reachable height of
    // the incoming heel. The final IK bounds use the rolled ankles.
    float limit = centre.y;
    if (state->stepping) {
        const float rise = Smooth(Clamp(t / .42f,0,1));
        const float lower = Smooth(Clamp((t - .36f) / .60f,0,1));
        const float flat = fminf(state->liftHeight,state->landHeight);
        const float apex = fminf(rear.position.y - .008f,flat + 1.65f * config->pelvisBob +
                                 fabsf(rear.position.y - state->landing.position.y));
        const float path = simd_mix(state->liftHeight,apex,rise);
        limit = simd_mix(path,fminf(state->landHeight,path),lower);
    }
    const float legLength = config->legs[0].upperLength + config->legs[0].lowerLength;
    const float extend = legLength * Clamp(state->speed,.40f,1.65f);
    state->supportHeight = fminf(limit,state->supportHeight + dt * extend);
    const float lean = state->stepping ? Clamp(state->grade * .48f,-.08f,.15f) : 0;
    state->trunkLean += (lean - state->trunkLean) * k;
}

LocomotionUpdate LocomotionBipedAdvance(LocomotionBiped *state, const LocomotionBipedConfig *config,
                                         const LocomotionBipedInput *input) {
    if (input->dt < 0 || !isfinite(input->dt) || (input->dt == 0 && state->initialized)) return LocomotionSkipped;
    if (!input->grounded) {
        state->initialized = false;
        return LocomotionSkipped;
    }
    if (!(config->swingDuration > 0 && config->maximumDelta > 0 && config->stepTrigger > 0 &&
          config->settleDistance > 0 && config->turnTrigger > 0 && config->turnSettle > 0 &&
          config->stanceFraction > .5f && config->stanceFraction < 1 && config->strideLength > 0 &&
          config->legs[0].upperLength > .01f && config->legs[0].lowerLength > .01f &&
          config->legs[1].upperLength > .01f && config->legs[1].lowerLength > .01f)) return LocomotionSkipped;
    const simd_float3 start = state->position;
    const simd_float3 travel = input->position - start;
    const float heading = state->yaw;
    const float turn = HeadingDelta(input->yaw, heading);
    if (!state->initialized || state->supportID != input->supportID || input->dt > config->maximumDelta ||
        simd_length_squared(travel) > config->resetDistance * config->resetDistance ||
        (!state->feet[0].sole.planted && !state->feet[1].sole.planted)) {
        ResetBiped(state, config, input);
        return LocomotionReset;
    }
    const simd_float3 velocity = travel * Ground / input->dt;
    const float priorSpeed = state->speed;
    state->speed = simd_length(velocity);
    const bool reversed = simd_dot(state->velocity, velocity) < 0;
    if (reversed) state->velocity = velocity;
    const float yawRate = turn / input->dt;
    const bool stop = priorSpeed > .1f && state->speed <= .1f;
    // Warp the remaining time on acceleration and when steering tightens.
    // The stance anchor stays fixed. Only the free foot can be redirected.
    const float period = StepDuration(config,state->speed,yawRate);
    const bool faster = state->stepping && state->speed > .1f && period < state->stepDuration * .86f;
    if (faster) state->stepDuration = period;
    if (reversed || stop || faster) {
        LocomotionBipedInput at = *input;
        at.position = state->position;
        if (faster) state->velocity = velocity;
        RetargetBiped(state, config, &at, yawRate);
    }
    float elapsed = 0;
    bool failed = false;
    while (elapsed < input->dt) {
        // Bound planning intervals so a slow frame can still cross a completed swing.
        float seconds = fminf(input->dt - elapsed, 1.f / 60);
        if (state->stepping) {
            const float event = !state->touchedDown && state->swing < LocomotionHeelStrike ? LocomotionHeelStrike : 1;
            const float untilEvent = state->stepDuration * (event - state->swing);
            if (untilEvent > .000001f) seconds = fminf(seconds, untilEvent);
        }
        elapsed += seconds;
        const float progress = elapsed / input->dt;
        state->position = start + travel * progress;
        state->yaw = HeadingDelta(heading + turn * progress, 0);
        state->velocity = simd_mix(state->velocity, velocity, 1 - expf(-seconds * 18));
        if (state->stepping) AdvanceBipedSwing(state, config, seconds);
        if (!state->stepping && !failed) {
            LocomotionBipedInput at = *input;
            at.position = state->position;
            if (!SelectBipedFoot(state, config, &at, velocity, yawRate)) failed = state->miss;
        }
        AdvanceBalance(state, config, seconds);
    }
    const simd_quatf bodyHeading = simd_quaternion(state->yaw, Up);
    for (int i = 0; i < LocomotionBipedFeet; ++i) {
        const LocomotionBipedLeg leg = config->legs[i];
        LocomotionBipedFoot *foot = &state->feet[i];
        const simd_float3 hip = state->position + simd_act(bodyHeading, leg.hip);
        const simd_float3 ankle = foot->sole.position + SoleOffset(foot->sole, leg.ankleFromSole);
        const simd_float3 delta = ankle - hip;
        if (simd_length_squared(delta) < .000001f) continue;
        const simd_float3 pole = Orthogonal(simd_act(bodyHeading, leg.bend), simd_normalize(delta));
        if (simd_length_squared(pole) > .000001f) foot->bend = simd_normalize(pole);
    }
    return LocomotionAdvanced;
}

LocomotionBipedPose LocomotionBipedEvaluate(const LocomotionBiped *state,
                                           const LocomotionBipedConfig *config) {
    if (!state->initialized || (!state->feet[0].sole.planted && !state->feet[1].sole.planted))
        return (LocomotionBipedPose){.slip = state->miss};
    LocomotionBipedPose pose = {
        .phase = state->phase, .speed = state->speed, .valid = true, .slip = state->miss,
    };
    const simd_quatf heading = simd_quaternion(state->yaw, Up);
    const int support = state->touchedDown ? state->swingFoot : 1 - state->swingFoot;
    const simd_float3 sway = simd_act(heading, (simd_float3){state->lateralShift, 0, state->forwardShift});
    pose.leftLoad = state->leftLoad;
    pose.trunkLean = state->trunkLean;

    pose.pelvisYaw = config->pelvisYaw * state->strideSwing;
    const simd_quatf pelvis = simd_quaternion(pose.pelvisYaw, Up);
    simd_float3 hips[LocomotionBipedFeet], ankles[LocomotionBipedFeet];
    // Subtract elevation already supplied by the movement controller.
    float elevation = state->supportHeight - state->position.y;
    float low = -config->pelvisDrop, high = config->pelvisRise + fmaxf(0, elevation);
    // A lower foot still constrains pelvis height through the end of push-off.
    for (int i=0; i<2; ++i) {
        const float ground = state->stepping && i==state->swingFoot ?
            fminf(state->feet[i].sole.position.y, state->landing.position.y) : state->feet[i].sole.position.y;
        low = fminf(low, ground - state->position.y - config->pelvisDrop);
    }
    float supportLow = low, supportHigh = high;
    for (int i = 0; i < LocomotionBipedFeet; ++i) {
        const LocomotionBipedLeg leg = config->legs[i];
        LocomotionSole sole = state->feet[i].sole;
        if (state->stepping && state->swingFoot == i) sole = SwingSole(state,config);
        else if (i != state->swingFoot && StanceRoll(state,state->swing) > 0)
            sole = PivotSole(sole,&leg,StanceRoll(state,state->swing));
        pose.contacts[i] = sole.position;
        if (sole.pivot) {
            const simd_float3 normal = state->stepping && i == state->swingFoot && state->swing >= LocomotionHeelStrike
                ? state->landing.normal : state->feet[i].sole.normal;
            const simd_float2 vertical = {simd_dot(normal,sole.forward),simd_dot(normal,sole.normal)};
            pose.contacts[i] += SoleOffset(sole,PivotOffset(&leg,vertical));
        }
        pose.soles[i] = sole;
        const simd_float3 localHip = config->pelvisPivot + simd_act(pelvis, leg.hip - config->pelvisPivot);
        hips[i] = state->position + simd_act(heading, localHip) + sway;
        ankles[i] = sole.position + SoleOffset(sole, leg.ankleFromSole);
        const simd_float3 offset = (hips[i] - ankles[i]);
        const float spanSquared = simd_length_squared(offset * Ground);
        const float maxReach = leg.upperLength + leg.lowerLength - .004f;
        const float minReach = fabsf(leg.upperLength - leg.lowerLength) + .008f;
        const float minimum = sqrtf(fmaxf(0, minReach * minReach - spanSquared)) - offset.y;
        const float maximum = spanSquared > maxReach * maxReach
            ? -INFINITY : sqrtf(maxReach * maxReach - spanSquared) - offset.y;
        // Preserve the swing target as it rolls onto the heel, provided the
        // weight-bearing leg can stay planted at that pelvis height.
        if (LocomotionSoleSupported(sole)) {
            low = fmaxf(low, minimum);
            high = fminf(high, maximum);
        }
        if (i == support && LocomotionSoleSupported(sole)) {
            supportLow = fmaxf(supportLow, minimum);
            supportHigh = fminf(supportHigh, maximum);
        }
    }
    if (low > high) {
        low = supportLow;
        high = supportHigh;
    }
    const float height = low <= high ? Clamp(elevation, low, high) : -config->pelvisDrop;
    pose.pelvisOffset = sway + Up * height;
    for (int i = 0; i < LocomotionBipedFeet; ++i) {
        const LocomotionBipedLeg leg = config->legs[i];
        const simd_float3 hip = hips[i] + Up * height;
        if (!LocomotionSoleSupported(pose.soles[i])) {
            // An airborne foot has no authority to pull the pelvis down.
            // Shorten an overextended swing while retaining knee flexion.
            const simd_float3 offset = ankles[i] - hip;
            const float length = leg.upperLength + leg.lowerLength - .004f;
            if (simd_length_squared(offset) > length * length) {
                const simd_float3 correction = simd_normalize(offset) * length - offset;
                pose.soles[i].position += correction;
                ankles[i] += correction;
            }
        }
        const LocomotionLegSolution solution = LocomotionSolveLeg(hip, ankles[i],
            leg.upperLength, leg.lowerLength, simd_act(heading, leg.bend), state->feet[i].bend);
        pose.legs[i] = solution.pose;
        if (!solution.reached) {
            pose.slip |= LocomotionSoleSupported(pose.soles[i]);
            pose.soles[i].pivot = LocomotionNoPivot;
            pose.soles[i].planted = false;
            pose.soles[i].position += solution.pose.foot - ankles[i];
        }
        if (!LocomotionSoleSupported(pose.soles[i])) pose.contacts[i] = pose.soles[i].position;
    }
    pose.supportPoint = simd_mix(pose.contacts[1],pose.contacts[0],pose.leftLoad);
    pose.balancePoint = state->position + sway +
        simd_act(heading,config->pelvisPivot + Forward * (.22f * state->trunkLean));
    pose.balancePoint.y = pose.supportPoint.y;
    return pose;
}
