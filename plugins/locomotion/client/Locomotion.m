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
static const float RollEnd = .14f;
static const float LandStart = .86f;
static const float ToePitch = .40f;
static const float HeelPitch = -.12f;
static const float FlatStart = .94f;
static const float PushOffDuration = .30f; // fraction of one swing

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
    simd_float3 rear = leg.heel;
    rear.z -= leg.ankleFromSole.y * tanf(-HeelPitch) + .01f;
    LocomotionSupport heel, ball;
    if (!SupportPoint(input, candidate + simd_act(heading, rear), yaw, &heel) ||
        !SupportPoint(input, candidate + simd_act(heading, leg.ball), yaw, &ball)) return false;
    simd_float3 normal = simd_normalize(heel.normal + ball.normal);
    if (simd_dot(heel.normal, ball.normal) < .94f) return false;
    const float mismatch = simd_dot(ball.point - heel.point, normal) - (leg.ball.y - rear.y);
    if (fabsf(mismatch) > .035f || simd_dot(heel.normal,ball.normal) < .9999f) {
        // A rigid sole cannot bridge a riser. Move it onto the nearer tread
        // and validate both ends again before committing to the landing.
        LocomotionSupport middle;
        if (!SupportPoint(input, (heel.point + ball.point) * .5f, yaw, &middle)) return false;
        const bool sameSlope = simd_dot(heel.normal,ball.normal) >= .9999f;
        const bool nearHeel = sameSlope ? fabsf(middle.point.y - heel.point.y) < fabsf(middle.point.y - ball.point.y)
            : simd_dot(middle.normal,heel.normal) > simd_dot(middle.normal,ball.normal);
        const float side = nearHeel ? -1 : 1;
        const simd_float3 shift = (ball.point - heel.point) * Ground * (.55f * side);
        if (!SupportPoint(input, heel.point + shift, yaw, &heel) ||
            !SupportPoint(input, ball.point + shift, yaw, &ball)) return false;
        normal = simd_normalize(heel.normal + ball.normal);
        if (simd_dot(heel.normal, ball.normal) < .94f ||
            fabsf(simd_dot(ball.point - heel.point, normal) - (leg.ball.y - rear.y)) > .035f) return false;
    }
    LocomotionSole frame = {
        .normal = normal,
        .forward = simd_normalize(Orthogonal(simd_act(heading, Forward), normal)),
        .planted = true,
    };
    frame.position = (heel.point - SoleOffset(frame, rear) +
                      ball.point - SoleOffset(frame, leg.ball)) * .5f;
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

static float BipedSwingDuration(const LocomotionBipedConfig *config, float speed) {
    return speed > .1f
        ? Clamp(config->strideLength * (1 - config->stanceFraction) / speed,
                config->swingDuration * .6f, config->swingDuration * 1.6f)
        : config->swingDuration;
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
    // Even a short first swing has to support a full following step.
    const float stanceTime = BipedSwingDuration(config,state->speed) *
        config->stanceFraction / (1 - config->stanceFraction);
    // Predict from heel contact. Planning from the end of the roll would
    // overshoot the landing by the distance travelled during foot flattening.
    const float leadTime = stanceTime * .5f - duration * (1 - LandStart);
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

static void PlanElevation(LocomotionBiped *state, const LocomotionBipedConfig *config) {
    const int i = state->swingFoot;
    const simd_quatf heading = simd_quaternion(state->yaw,Up);
    const simd_float3 root = state->position;
    const float remaining = fmaxf(0,LandStart-state->swing);
    const simd_float3 future = root + (state->speed > .1f ? state->velocity * (state->stepDuration * remaining) : (simd_float3){0});
    const LocomotionBipedLeg leg = config->legs[i];
    if (!state->retargeted) state->liftHeight = state->supportHeight;
    state->landHeight = ReachHeight(leg,state->landing,future,heading) - .008f;
}

static float ToeEnd(const LocomotionBiped *state) {
    // When double support has already rolled the boot, only finish the
    // remaining rotation. Waiting a full roll here would extend the knee twice.
    return RollEnd * (1 - fminf(state->pushOff / PushOffDuration,.95f));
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
    state->retargetPhase = ToeEnd(state);
    state->swing = 0;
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
    const float duration = BipedSwingDuration(config, state->speed);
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
    if (error[foot] <= 1 && !mustTransfer) {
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

static LocomotionSole PivotSole(LocomotionSole sole, const LocomotionBipedLeg *leg, float angle) {
    const simd_float3 pivot = angle > 0 ? leg->ball : leg->heel;
    const simd_float3 up = sole.normal;
    const simd_float3 pivotWorld = sole.position + SoleOffset(sole, pivot);
    const simd_quatf pitch = simd_quaternion(angle, simd_cross(up, sole.forward));
    sole.normal = simd_act(pitch, up);
    sole.forward = simd_act(pitch, sole.forward);
    sole.position = pivotWorld - SoleOffset(sole, pivot);
    if (leg->outsole[0].x < leg->outsole[4].x) {
        // Keep the lowest rotated point on the contact plane, even as the
        // contact moves from the curved end of the shoe to its flat base.
        const simd_float2 vertical = {simd_dot(up,sole.forward),simd_dot(up,sole.normal)};
        float lowest = INFINITY;
        for (int j=0; j<5; ++j) lowest = fminf(lowest,simd_dot(vertical,leg->outsole[j]));
        sole.position += up * (pivot.z * vertical.x - lowest);
    }
    sole.planted = false;
    return sole;
}

static float ToeRoll(const LocomotionBiped *state, float swing) {
    const float start = fminf(state->pushOff / PushOffDuration,1);
    return ToePitch * simd_mix(start,1.f,swing / ToeEnd(state));
}

static LocomotionSole SwingSole(const LocomotionBiped *state, const LocomotionBipedConfig *config) {
    const LocomotionBipedFoot foot = state->feet[state->swingFoot];
    const LocomotionBipedLeg leg = config->legs[state->swingFoot];
    if (state->swing <= ToeEnd(state))
        return PivotSole(foot.sole, &leg, ToeRoll(state,state->swing));
    if (state->swing >= FlatStart) return state->landing;
    if (state->swing >= LandStart)
        return PivotSole(state->landing, &leg, HeelPitch * Smooth((FlatStart - state->swing) / (FlatStart - LandStart)));
    const bool continuing = state->retargetPhase > ToeEnd(state);
    const LocomotionSole from = continuing ? state->swingOrigin : PivotSole(foot.sole, &leg, ToePitch);
    const LocomotionSole to = PivotSole(state->landing, &leg, HeelPitch);
    const float t = (state->swing - state->retargetPhase) / (LandStart - state->retargetPhase);
    // Clear the leading edge before moving the toe across it. On descent
    // reverse the sequence so the heel passes the edge before lowering.
    const float rise = state->landing.position.y - foot.sole.position.y;
    const float ledge = Clamp((fabsf(rise) - .025f) / .070f, 0, 1);
    const float hold = .32f * ledge;
    const float advance = t + .45f * t * (1 - t) * (1 - ledge);
    const float ease = Smooth(Clamp((advance - (rise > 0 ? hold : 0)) / (1 - hold), 0, 1));
    const float lift = Smooth(Clamp((advance - (rise < 0 ? 2 * hold : 0)) / (1 - 2 * hold), 0, 1));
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
    return (LocomotionSole){
        .position = simd_mix(from.position, to.position, ease) + tangent + Up * (clearance * arc * arc + rise * (lift - ease)),
        .normal = normal, .forward = simd_normalize(Orthogonal(heading, normal)),
    };
}

static void RetargetBiped(LocomotionBiped *state, const LocomotionBipedConfig *config,
                          const LocomotionBipedInput *input, float yawRate) {
    if (!state->stepping || state->retargeted || state->swing >= .65f || state->probes >= 4) return;
    const int foot = state->swingFoot;
    const LocomotionSole origin = SwingSole(state, config);
    const float timeLeft = state->stepDuration * (1 - state->swing);
    const bool airborne = state->swing > ToeEnd(state);
    // Take the tangent of the actual clearance curve, including ledge timing.
    // Retargeting occurs at most once on a stop or reversal.
    simd_float3 tangent = {0};
    if (airborne) {
        const float phase = state->swing;
        const float delta = fminf(.002f, phase - ToeEnd(state));
        state->swing -= delta;
        tangent = (origin.position - SwingSole(state,config).position) / delta;
        state->swing = phase;
    }
    state->retargeted = true;
    if (!PlanBipedLanding(state, config, input, foot, timeLeft, yawRate)) return;
    PlanElevation(state, config);
    if (!airborne) return;
    state->swingOrigin = origin;
    state->swingTangent = tangent * (LandStart - state->swing);
    state->retargetPhase = state->swing;
}

static void AdvanceBipedSwing(LocomotionBiped *state, const LocomotionBipedConfig *config,
                              float seconds) {
    const int foot = state->swingFoot;
    state->swing += seconds / state->stepDuration;
    if (state->swing >= 1 - .000001f) state->swing = 1;
    state->phase = fmodf(.5f * (foot + state->swing), 1);
    if (!state->touchedDown && state->swing >= LandStart) {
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
    if (state->touchedDown && state->swing >= FlatStart)
        state->pushOff = state->speed > .1f ? state->swing - FlatStart : 0;
    if (state->swing == 1) {
        state->feet[foot].sole = state->landing;
        state->feet[foot].sole.planted = state->touchedDown;
        state->stepping = false;
        state->nextFoot = 1 - foot;
    }
}

// The contact centre moves from heel to sole to toe. A swing target
// carries no load until its heel is within the touchdown tolerance.
static simd_float3 SupportCentre(const LocomotionBiped *state, const LocomotionBipedConfig *config) {
    simd_float3 points[] = {state->feet[0].sole.position, state->feet[1].sole.position};
    if (state->stepping) {
        const int i = state->swingFoot;
        if (state->touchedDown) {
            float heel = fmaxf(0,(FlatStart - state->swing) / (FlatStart - LandStart));
            points[i] = state->landing.position + heel * SoleOffset(state->landing, config->legs[i].heel);
        } else if (state->swing < ToeEnd(state)) {
            points[i] += SoleOffset(state->feet[i].sole, config->legs[i].ball) * (state->swing / ToeEnd(state));
        }
    }
    return simd_mix(points[1], points[0], state->leftLoad);
}

static void AdvanceBalance(LocomotionBiped *state, const LocomotionBipedConfig *config, float dt) {
    const bool transferring = !state->stepping && state->settling && state->speed > .1f && state->touchedDown;
    float target = .5f;
    if (transferring) {
        // Keep loading the leading leg through double support. Roll the
        // trailing shoe immediately instead of waiting for the next swing.
        target = state->nextFoot == 0 ? 0 : 1;
        state->pushOff = fminf(.36f,state->pushOff + dt / state->stepDuration);
    } else if (state->stepping) {
        const float stance = state->swingFoot == 0 ? 0 : 1;
        target = state->touchedDown ? 1 - stance : stance;
    } else if (!state->feet[0].sole.planted || !state->feet[1].sole.planted) {
        target = state->feet[0].sole.planted ? 1 : 0;
    }
    if (!transferring && !state->stepping && state->pushOff > 0)
        state->pushOff = fmaxf(0,state->pushOff - dt / state->stepDuration);
    // Rate-limit the transfer during double support, completing it by toe-off.
    float rate = 1.f / fmaxf(.04f, state->stepDuration * (1 - LandStart + RollEnd));
    state->leftLoad += Clamp(target - state->leftLoad, -rate * dt, rate * dt);
    if (state->stepping && !state->touchedDown && state->swing >= ToeEnd(state)) state->leftLoad = target;
    const simd_float3 centre = SupportCentre(state, config);
    const simd_float3 offset = simd_act(simd_quaternion(-state->yaw, Up), centre - state->position);
    const float k = 1 - expf(-dt * 14);
    const float width = fmaxf(.04f, fabsf(config->legs[0].sole.x - config->legs[1].sole.x) * .5f);
    const float shift = config->pelvisSway * Clamp(offset.x / width, -1.3f, 1.3f);
    state->lateralShift += (shift - state->lateralShift) * k;
    const float forward = simd_dot(state->velocity, simd_act(simd_quaternion(state->yaw, Up), Forward));
    state->forwardShift += (Clamp(offset.z * .13f + forward * .015f, -.045f, .045f) - state->forwardShift) * k;
    // Lead contact slightly. Filter across double support, replanning and stops
    // so the torso keeps its momentum when the planted feet are stationary.
    const float stride = Clamp(forward / 1.05f, -1.24f, 1.24f);
    state->strideSwing += (stride * cosf(2 * Pi * state->phase + .66f) - state->strideSwing) * k;
    // Retain the reachable height during push-off. As the trailing foot
    // releases, the loaded leg extends at a bounded speed instead of popping.
    float limit = centre.y;
    if (transferring) {
        // The leading knee absorbs the initial transfer. Recover only as
        // the trailing heel rises, keeping the height continuous at toe-off.
        const float recover = config->pelvisBob * Smooth(state->pushOff / .36f);
        limit = fminf(state->landHeight + recover,limit);
    } else if (state->stepping) {
        const float t = state->swing;
        const float mid = state->feet[1-state->swingFoot].sole.position.y;
        const float rise = Smooth(Clamp(t / .50f, 0, 1));
        const float lower = Smooth(Clamp((t - .26f) / .68f, 0, 1));
        const float flat = fminf(state->liftHeight,state->landHeight);
        const float apex = fminf(mid - .014f,flat + 1.65f * config->pelvisBob + fabsf(mid - state->landing.position.y));
        const float path = simd_mix(state->liftHeight,apex,rise);
        limit = fminf(limit,simd_mix(path,fminf(state->landHeight,path),lower));
    }
    const float legLength = config->legs[0].upperLength + config->legs[0].lowerLength;
    const float extend = legLength * Clamp(state->speed, .65f, 1.65f);
    if (state->stepping && state->swing < FlatStart) {
        const int support = 1 - state->swingFoot;
        limit = fminf(limit,ReachHeight(config->legs[support],state->feet[support].sole,
                                      state->position,simd_quaternion(state->yaw,Up)));
    }
    state->supportHeight = fminf(limit, state->supportHeight + dt * extend);
    float rise = state->stepping ? state->landing.position.y - state->feet[1-state->swingFoot].sole.position.y : 0;
    state->trunkLean += (Clamp(rise * .75f, -.045f, .12f) - state->trunkLean) * k;
}

void LocomotionBipedAdvance(LocomotionBiped *state, const LocomotionBipedConfig *config,
                           const LocomotionBipedInput *input) {
    if (input->dt < 0 || !isfinite(input->dt) || (input->dt == 0 && state->initialized)) return;
    if (!input->grounded) {
        state->initialized = false;
        return;
    }
    if (!(config->swingDuration > 0 && config->maximumDelta > 0 && config->stepTrigger > 0 &&
          config->settleDistance > 0 && config->turnTrigger > 0 && config->turnSettle > 0 &&
          config->stanceFraction > .5f && config->stanceFraction < 1 && config->strideLength > 0 &&
          config->legs[0].upperLength > .01f && config->legs[0].lowerLength > .01f &&
          config->legs[1].upperLength > .01f && config->legs[1].lowerLength > .01f)) return;
    const simd_float3 start = state->position;
    const simd_float3 travel = input->position - start;
    const float heading = state->yaw;
    const float turn = HeadingDelta(input->yaw, heading);
    if (!state->initialized || state->supportID != input->supportID || input->dt > config->maximumDelta ||
        simd_length_squared(travel) > config->resetDistance * config->resetDistance ||
        (!state->feet[0].sole.planted && !state->feet[1].sole.planted)) {
        ResetBiped(state, config, input);
        return;
    }
    const simd_float3 velocity = travel * Ground / input->dt;
    const float priorSpeed = state->speed;
    state->speed = simd_length(velocity);
    const bool reversed = simd_dot(state->velocity, velocity) < 0;
    if (reversed) state->velocity = velocity;
    if (reversed || (priorSpeed > .1f && state->speed <= .1f)) {
        LocomotionBipedInput at = *input;
        at.position = state->position;
        RetargetBiped(state, config, &at, turn / input->dt);
    }
    float elapsed = 0;
    bool failed = false;
    while (elapsed < input->dt) {
        // Bound planning intervals so a slow frame can still cross a completed swing.
        float seconds = fminf(input->dt - elapsed, 1.f / 60);
        if (state->stepping) {
            const float event = !state->touchedDown && state->swing < LandStart ? LandStart : 1;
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
            if (!SelectBipedFoot(state, config, &at, velocity, turn / input->dt)) failed = state->miss;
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
}

LocomotionBipedPose LocomotionBipedEvaluate(const LocomotionBiped *state,
                                           const LocomotionBipedConfig *config) {
    if (!state->initialized || (!state->feet[0].sole.planted && !state->feet[1].sole.planted))
        return (LocomotionBipedPose){.slip = state->miss};
    LocomotionBipedPose pose = {
        .phase = state->phase, .speed = state->speed, .valid = true, .slip = state->miss,
    };
    const simd_quatf heading = simd_quaternion(state->yaw, Up);
    const bool settled = state->touchedDown && state->swing >= FlatStart;
    const int support = settled ? state->swingFoot : 1 - state->swingFoot;
    const simd_float3 sway = simd_act(heading, (simd_float3){state->lateralShift, 0, state->forwardShift});
    pose.leftLoad = state->leftLoad;
    pose.trunkLean = state->trunkLean;
    pose.supportPoint = SupportCentre(state, config);
    pose.balancePoint = state->position + sway + simd_act(heading, Forward) * (.22f * state->trunkLean);
    pose.balancePoint.y = pose.supportPoint.y;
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
        else if (settled && i != support && state->pushOff > 0)
            sole = PivotSole(sole,&leg,ToeRoll(state,0));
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
        low = fmaxf(low, minimum);
        high = fminf(high, maximum);
        if (i == support && sole.planted) {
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
        const LocomotionLegSolution solution = LocomotionSolveLeg(hips[i] + Up * height, ankles[i],
            leg.upperLength, leg.lowerLength, simd_act(heading, leg.bend), state->feet[i].bend);
        pose.legs[i] = solution.pose;
        if (!solution.reached) {
            pose.slip |= pose.soles[i].planted;
            pose.soles[i].planted = false;
            pose.soles[i].position += solution.pose.foot - ankles[i];
        }
    }
    return pose;
}
