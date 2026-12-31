#include "../review/LocomotionReview.h"
#include "../Locomotion.h"
#include <assert.h>
#include <math.h>
#include <string.h>

// MARK: - Compact motion stream

static void PutFloat(uint8_t *p, float value) {
    uint32_t bits;
    memcpy(&bits,&value,sizeof(bits));
    for (unsigned i=0; i<4; ++i) p[i]=(uint8_t)(bits>>(8*i));
}

static void CheckClipBank(void) {
    uint8_t bytes[128]={0};
    uint8_t *p=bytes;
    memcpy(p,"LCP2",4); p+=4; *p++=1;
    *p++=4; memcpy(p,"walk",4); p+=4;
    *p++=1; *p++=0; *p++=2; *p++=2; *p++=1;
    *p++=4; memcpy(p,"Hips",4); p+=4; *p++=0;
    *p++=4; memcpy(p,"Head",4); p+=4; *p++=0;
    PutFloat(p,.1f); PutFloat(p+4,.2f); PutFloat(p+8,1.f); p+=12;
    uint8_t *frames=p;
    for (int i=0; i<2; ++i) {
        PutFloat(p,i*.2f);
        p[26]=255; p[27]=127;
        p[28]=0; p[29]=0x20; // Left ankle height of one leg length.
        p[30]=0; p[31]=4; // Left ankle speed of one leg length per second.
        p+=44;
    }
    size_t size=(size_t)(p-bytes);
    LocomotionClipBank bank={0};
    assert(LocomotionClipBankRead(&bank,bytes,size));
    assert(bank.count==1 && bank.clips[0].ticks==1 && bank.clips[0].repeats==2);
    assert(LocomotionClipFind(&bank,"walk")==bank.clips);
    assert(!LocomotionClipFind(&bank,"idle"));
    assert(LocomotionClipChannel(bank.clips,"Hips")==0);
    assert(LocomotionClipChannel(bank.clips,"Head")==0);
    assert(LocomotionClipChannel(bank.clips,"Foot")==-1);
    float root[5];
    simd_quatf rotations[1];
    LocomotionPlantMarker markers[2][2];
    assert(LocomotionClipFrame(bank.clips,1,root,rotations,1,markers));
    assert(fabsf(root[0]-.2f)<1.e-6f && markers[0][0].height==1 && markers[0][0].speed==1);
    assert(fabsf(rotations[0].vector.w-1)<1.e-6f);
    assert(!LocomotionClipFrame(bank.clips,2,root,rotations,1,markers));
    assert(!LocomotionClipBankRead(&bank,bytes,size-1));
    frames[26]=0;
    assert(!LocomotionClipBankRead(&bank,bytes,size));
    frames[26]=255;
    memcpy(bytes+22,bytes+16,4); // The second name duplicates the first.
    assert(!LocomotionClipBankRead(&bank,bytes,size));
}

static void CheckTiming(void) {
    const float rate = LocomotionPlaybackRate(-6, 2, 2);
    assert(rate == 1.5f);
}

static void CheckFlow(void) {
    const LocomotionFlowNode nodes[] = {{0,2,false}, {2,2,true}, {4,1,true}, {0,0,false}, {0,0,false}};
    const LocomotionTransition edges[] = {{1,2,1}, {4,0,3}, {0,0,2}, {8,0,4}, {0,0,1}};
    const LocomotionFlow flow = {nodes, edges, 5, 5};
    assert(LocomotionFlowSelect(&flow, 0, 0) == 0);
    assert(LocomotionFlowSelect(&flow, 0, 1) == 0); // Closed conduit loop
    assert(LocomotionFlowSelect(&flow, 0, 5) == 3); // Fall through a dead end
    assert(LocomotionFlowSelect(&flow, 0, 13) == 4); // First match wins
    assert(LocomotionFlowSelect(&flow, 0, 15) == 3);
    assert(LocomotionFlowSelect(&flow, 3, 15) == 3);

    const float a[] = {0,.2f,.2f,.6f,1}, b[] = {0,.1f,.3f,.5f,1};
    assert(LocomotionSyncPhase(.2f,a,b,5) == .3f);
    assert(fabsf(LocomotionSyncPhase(.4f,a,b,5)-.4f) < .00001f);
    assert(LocomotionSyncPhase(.2f,b,a,5) == .2f);
    assert(LocomotionSyncPhase(0,a,b,5) == 0 && LocomotionSyncPhase(1,a,b,5) == 1);
    assert(isnan(LocomotionSyncPhase(-1,a,b,5)) && isnan(LocomotionSyncPhase(NAN,a,b,5)));
    assert(isnan(LocomotionSyncPhase(.1f,a,(float[]){0,.3f,.2f,.9f,1},5)));

    float pose[] = {2,2,2};
    const float values[] = {4,4,4}, mask[] = {0,.5f,1};
    LocomotionBlendLayer(pose,values,mask,3,.5f,LocomotionOverride);
    assert(pose[0] == 2 && pose[1] == 2.5f && pose[2] == 3);
    LocomotionBlendLayer(pose,values,mask,3,1,LocomotionAdditive);
    assert(pose[0] == 2 && pose[1] == 4.5f && pose[2] == 7);
}

static void CheckWaypoints(void) {
    simd_float3 point = {0}, corner = {2,0,0}, end = {2,1,0};
    float budget = 1.25f;
    LocomotionStep step = LocomotionAdvanceWaypoint(&point, corner, 2, .001f, &budget);
    assert(step.arrived && step.seconds == 1 && budget == .25f && simd_equal(point, corner));
    step = LocomotionAdvanceWaypoint(&point, corner, 2, .001f, &budget);
    assert(step.arrived && step.seconds == 0 && budget == .25f);
    step = LocomotionAdvanceWaypoint(&point, end, 2, .001f, &budget);
    assert(!step.arrived && point.y == .5f && step.seconds == .25f && budget == 0);
    budget = .25f;
    step = LocomotionAdvanceWaypoint(&point, end, 2, .001f, &budget);
    assert(step.arrived && simd_equal(point, end) && budget == 0);
}

static void CheckPairedGait(void) {
    const simd_float3 stance[] = {
        {-.6f, 0, .4f}, {.6f, 0, -.4f}, {-.6f, 0, -.4f},
        {.6f, 0, .4f}, {-.7f, 0, 0}, {.7f, 0, 0},
    };
    const LocomotionGaitConfig config = {
        .stance = stance, .legCount = 6,
        .swingDuration = .2f, .stepTrigger = .2f, .turnLeadLimit = .25f,
        .landingRadius = 1.2f, .swingHeight = .2f, .resetDistance = 1,
        .maximumDelta = .25f, .headingResponse = 16, .crouchResponse = 12,
        .chassis = {0, .8f, 0}, .crouchOffset = {0, -.15f, 0}, .hipScale = {.5f, 0, .5f},
        .bounceHeight = .02f, .upperLength = .55f, .lowerLength = .9f,
        .kneeHeight = .5f, .kneeDepthScale = .4f,
    };
    LocomotionGait gait = {0};
    LocomotionGaitConfig invalid = config;
    invalid.legCount = LocomotionMaxLegs + 2;
    LocomotionGaitUpdate(&gait, &invalid, (simd_float3){0}, 0, false, .1f);
    assert(!gait.initialized);
    LocomotionPose pose = LocomotionGaitUpdate(&gait, &config, (simd_float3){0}, 0, false, 0);
    assert(gait.initialized && !gait.stepping);
    for (int i = 0; i < config.legCount; ++i) {
        const LocomotionLegPose leg = pose.legs[i];
        assert(simd_distance(leg.foot, stance[i]) < .0001f);
        assert(fabsf(simd_distance(leg.hip, leg.knee) - config.upperLength) < .0001f);
        assert(fabsf(simd_distance(leg.knee, leg.foot) - config.lowerLength) < .0001f);
    }

    const simd_float3 position = {.3f, 0, 0};
    for (int pair = 0; pair < 3; ++pair) {
        LocomotionGaitUpdate(&gait, &config, position, 0, false, .2f);
        assert(gait.stepping && gait.pair == pair && gait.swing == 0);
    }
    LocomotionGaitUpdate(&gait, &config, position, 0, false, .2f);
    assert(!gait.stepping && gait.nextPair == 0);
    for (int i = 0; i < config.legCount; ++i)
        assert(simd_distance(gait.feet[i].planted, position + stance[i]) < .0001f);
}

static void CheckAnalyticLeg(void) {
    const simd_float3 hip = {0, 0, 0}, target = {0, -.68f, .14f}, bend = {0, 0, 1};
    LocomotionLegSolution solution = LocomotionSolveLeg(hip, target, .41f, .37f, bend, (simd_float3){0});
    assert(solution.reached && simd_distance(solution.pose.foot, target) < .00001f);
    assert(fabsf(simd_distance(solution.pose.hip, solution.pose.knee) - .41f) < .00001f);
    assert(fabsf(simd_distance(solution.pose.knee, solution.pose.foot) - .37f) < .00001f);
    assert(solution.pose.knee.z > .14f);
    solution = LocomotionSolveLeg(hip, (simd_float3){0, -1, 0}, .41f, .37f, -bend, bend);
    assert(!solution.reached && fabsf(solution.pose.foot.y + .78f) < .00001f);
    solution = LocomotionSolveLeg(hip, hip, .4f, .4f, (simd_float3){0, 1, 0}, bend);
    assert(solution.reached && simd_equal(solution.pose.foot, hip) && solution.pose.knee.z == .4f);
    solution = LocomotionSolveLeg(hip, hip, .4f, .2f, bend, bend);
    assert(!solution.reached && fabsf(simd_distance(solution.pose.knee, solution.pose.foot) - .2f) < .00001f);
}

static LocomotionBipedConfig BipedFixture(void) {
    LocomotionBipedConfig config = LocomotionBipedDefaults();
    config.legs[0] = (LocomotionBipedLeg){
        .hip = {.10f, .99f, -.01f}, .sole = {.13f, 0, .03f},
        .ankleFromSole = {.006f, .10f, -.05f}, .bend = {0, 0, 1},
        .heel = {0, 0, -.11f}, .ball = {0, 0, .10f}, .upperLength = .47f, .lowerLength = .44f,
    };
    config.legs[1] = (LocomotionBipedLeg){
        .hip = {-.10f, .99f, 0}, .sole = {-.14f, 0, .02f},
        .ankleFromSole = {-.008f, .10f, -.05f}, .bend = {0, 0, 1},
        .heel = {0, 0, -.10f}, .ball = {0, 0, .11f}, .upperLength = .46f, .lowerLength = .45f,
    };
    config.pelvisPivot = (simd_float3){0, .99f, 0};
    config.pelvisYaw = .045f;
    return config;
}

static void CheckController(int rate) {
    const LocomotionBipedConfig config = BipedFixture();
    LocomotionHumanoidMotion motion = {0};
    LocomotionBipedInput input = {.grounded=true, .dt=1.f/rate};
    LocomotionHumanoidAdvance(&motion,&config,&input);
    assert(motion.node == LocomotionIdle && motion.weights[LocomotionIdle] == 1);
    for (int i=0; i<rate*4; ++i) {
        if (i<rate) input.position.z += input.dt;
        if (i>=2*rate && i<3*rate) input.yaw += input.dt * 2;
        LocomotionHumanoidAdvance(&motion,&config,&input);
        float weight = 0;
        for (int j=0; j<LocomotionMotionCount; ++j) weight += motion.weights[j];
        assert(fabsf(weight-1) < .00001f && motion.stepPhase >= 0 && motion.stepPhase <= 1);
        if (i<rate) assert(motion.node == (motion.gait.contactSequence ? LocomotionWalking : LocomotionStarting));
        if (i==rate) assert(motion.node == LocomotionBraking && motion.direction.y > .99f);
        if (i==2*rate-1) assert(motion.node == LocomotionIdle);
        if (i>=2*rate && i<3*rate) assert(motion.node == LocomotionTurning && motion.turn > 0);
    }
    assert(motion.node == LocomotionIdle && motion.weights[LocomotionIdle] == 1);
    // Interrupt a blend on the next frame, keeping the in-flight mixture.
    input.position.x += input.dt;
    LocomotionHumanoidAdvance(&motion,&config,&input);
    const float prior = motion.weights[LocomotionStarting];
    input.yaw -= input.dt;
    LocomotionHumanoidAdvance(&motion,&config,&input);
    assert(motion.node == LocomotionTurning && motion.from[LocomotionStarting] == prior);
    assert(motion.weights[LocomotionStarting] > 0 && motion.weights[LocomotionStarting] < prior);
    input.position.x += 10;
    LocomotionHumanoidAdvance(&motion,&config,&input);
    assert(motion.weights[LocomotionIdle] == 1 && motion.turn == 0 && motion.stepPhase == 0);
}

typedef struct { int calls; uint64_t id; float height; } FixtureFloor;

static bool QueryFloor(void *context, simd_float3 candidate, float yaw,
                       uint64_t supportID, LocomotionSupport *support) {
    (void)yaw;
    FixtureFloor *floor = context;
    ++floor->calls;
    assert(supportID == 7);
    *support = (LocomotionSupport){
        .point = {candidate.x, floor->height, candidate.z}, .normal = {0, 1, 0}, .id = floor->id,
    };
    return true;
}

static void CheckBipedPose(LocomotionBipedPose pose, LocomotionBipedPose previous,
                           const LocomotionBipedConfig *config) {
    assert(pose.valid && LocomotionBipedSupportMask(&pose) && !pose.slip);
    for (int i = 0; i < LocomotionBipedFeet; ++i) {
        const LocomotionLegPose leg = pose.legs[i];
        assert(fabsf(simd_distance(leg.hip, leg.knee) - config->legs[i].upperLength) < .001f);
        assert(fabsf(simd_distance(leg.knee, leg.foot) - config->legs[i].lowerLength) < .001f);
        if (pose.soles[i].planted && previous.soles[i].planted) {
            assert(simd_distance(pose.soles[i].position, previous.soles[i].position) < .005f);
            assert(simd_distance(pose.soles[i].forward, previous.soles[i].forward) < .00001f);
        }
    }
}

static uint64_t CheckBipedWalk(int frames) {
    LocomotionBipedConfig config = BipedFixture();
    LocomotionBiped state = {0};
    FixtureFloor floor = {.id = 7, .height = 1.5f};
    LocomotionBipedInput input = {
        .position = {0, 1.5f, 0}, .grounded = true, .supportID = 7, .query = QueryFloor, .context = &floor,
    };
    LocomotionBipedAdvance(&state, &config, &input);
    LocomotionBipedPose previous = LocomotionBipedEvaluate(&state, &config);
    assert(floor.calls == 4 && !state.contactSequence && !state.stepping);
    uint64_t stopped = 0, sequence = 0;
    float lastYaw = 0;
    for (int frame = 1; frame <= 8 * frames; ++frame) {
        const float time = (float)frame / frames;
        input.dt = 1.f / frames;
        if (time <= 1) input.yaw = .045f * sinf(time * 16);
        else if (time <= 2) input.yaw = (time - 1) * 1.57079633f;
        else if (time <= 3) input.yaw = 1.57079633f;
        else if (time <= 5) input.position.x += 2.4f / frames;
        else if (time <= 5.5f) input.position.x -= 2.4f / frames;
        LocomotionBipedAdvance(&state, &config, &input);
        const int probes = floor.calls;
        LocomotionBipedPose pose = LocomotionBipedEvaluate(&state, &config);
        assert(LocomotionBipedEvaluate(&state, &config).phase == pose.phase && floor.calls == probes);
        CheckBipedPose(pose, previous, &config);
        assert(state.contactSequence - sequence <= 1);
        if (time <= 1) assert(state.contactSequence == 0 && !state.stepping);
        if (time == 3) {
            assert(state.contactSequence >= 2 && !state.stepping);
            for (int i = 0; i < LocomotionBipedFeet; ++i) {
                lastYaw = atan2f(pose.soles[i].forward.x, pose.soles[i].forward.z);
                assert(fabsf(lastYaw - input.yaw) < config.turnSettle);
            }
        }
        if (time == 7) stopped = state.contactSequence;
        previous = pose;
        sequence = state.contactSequence;
    }
    assert(sequence > 10 && sequence == stopped && !state.stepping);
    assert(previous.soles[0].planted && previous.soles[1].planted);
    assert(floor.calls <= 4 + 4 * (int)sequence);
    input.dt = 0;
    input.position.x += .3f;
    LocomotionBipedAdvance(&state, &config, &input);
    assert(simd_distance(LocomotionBipedEvaluate(&state, &config).soles[0].position, previous.soles[0].position) == 0);
    input.dt = 1.f / frames;
    input.grounded = false;
    LocomotionBipedAdvance(&state, &config, &input);
    assert(!LocomotionBipedEvaluate(&state, &config).valid);
    input.grounded = true;
    floor.id = 6;
    LocomotionBipedAdvance(&state, &config, &input);
    assert(!LocomotionBipedEvaluate(&state, &config).valid);
    floor.id = 7;
    LocomotionBipedAdvance(&state, &config, &input);
    assert(LocomotionBipedEvaluate(&state, &config).valid && state.contactSequence == sequence);
    return sequence;
}

static void CheckExtendedBiped(int frames, float speed) {
    LocomotionBipedConfig config = BipedFixture();
    config.legs[0].hip.y = config.legs[1].hip.y = .9314f;
    config.legs[0].ankleFromSole.y = config.legs[1].ankleFromSole.y = .1049f;
    config.legs[0].upperLength = .4061f;
    config.legs[0].lowerLength = .4210f;
    config.legs[1].upperLength = .4084f;
    config.legs[1].lowerLength = .4205f;
    config.pelvisPivot.y = .9314f;
    config.strideLength = 1.36f * (.4061f + .4210f);
    LocomotionBiped state = {0};
    LocomotionBipedInput input = {.position = {81, 20, -42}, .grounded = true};
    LocomotionBipedAdvance(&state, &config, &input);
    input.dt = 1.f / frames;
    input.yaw = 1.57079633f;
    for (int i = 0; i < frames * 2; ++i) LocomotionBipedAdvance(&state, &config, &input);
    LocomotionBipedPose previous = LocomotionBipedEvaluate(&state, &config);
    assert(previous.soles[0].planted && previous.soles[1].planted && state.contactSequence >= 2);
    const uint64_t turned = state.contactSequence;
    for (int i = 0; i < frames; ++i) {
        input.dt = i == frames / 2 ? .11f : 1.f / frames;
        input.position.x += speed * input.dt;
        LocomotionBipedAdvance(&state, &config, &input);
        const LocomotionBipedPose pose = LocomotionBipedEvaluate(&state, &config);
        // A dropped frame can contain both the lift and landing of a foot.
        CheckBipedPose(pose, input.dt > .1f ? (LocomotionBipedPose){0} : previous, &config);
        previous = pose;
    }
    assert(state.contactSequence > turned + 2);
}

// Once walking has settled, a stride advances the body by the configured
// distance. A reach prediction alone must not trigger a flurry of short steps.
static void CheckStrideDistance(void) {
    LocomotionBipedConfig config = BipedFixture();
    config.strideLength = 1.2f;
    LocomotionBiped state = {0};
    LocomotionBipedInput input = {.grounded=true, .dt=1.f/60};
    uint64_t start = 0;
    for (int tick=0; tick<=360; ++tick) {
        input.position.z = 1.4f * tick / 60;
        LocomotionBipedAdvance(&state, &config, &input);
        if (tick==60) start = state.contactSequence;
        const LocomotionBipedPose pose = LocomotionBipedEvaluate(&state, &config);
        assert(pose.valid && !pose.slip);
    }
    const float expected = 2 * 5 * 1.4f / config.strideLength;
    assert(fabsf((state.contactSequence - start) - expected) < 1.5f);
}

static bool QueryGrade(void *context, simd_float3 point, float yaw,
                       uint64_t id, LocomotionSupport *support) {
    (void)yaw;
    const float grade = *(const float *)context;
    point.y = grade * point.z;
    *support = (LocomotionSupport){.point=point, .normal={0,1,-grade}, .id=id};
    return true;
}

// Compare the same phase on three constant grades. Check the physical
// contacts even while neither entire sole is flat on the surface.
static simd_float2 CheckTransfer(float grade, int rate, int lead) {
    LocomotionBipedConfig config = BipedFixture();
    config.strideLength = 1.2f;
    LocomotionBiped state = {.nextFoot=lead};
    LocomotionBipedInput input = {.grounded=true,.dt=1.f/rate,.query=QueryGrade,.context=&grade};
    LocomotionBipedPose previous = {0};
    simd_float2 sum = {0};
    int samples = 0, events = 0;
    for (int tick=0; tick<6*rate; ++tick) {
        input.position.z = 1.05f * tick / rate;
        input.position.y = grade * input.position.z;
        LocomotionBipedAdvance(&state,&config,&input);
        const LocomotionBipedPose pose = LocomotionBipedEvaluate(&state,&config);
        assert(pose.valid && !pose.slip && LocomotionBipedSupportMask(&pose));
        for (int i=0; i<2; ++i) {
            if (!LocomotionSoleSupported(pose.soles[i])) continue;
            const simd_float3 p = pose.contacts[i];
            assert(fabsf(p.y - grade * p.z)<.0001f);
            if (pose.soles[i].pivot && previous.soles[i].pivot==pose.soles[i].pivot)
                assert(simd_distance(p,previous.contacts[i])<.0001f);
        }
        if (tick>rate && pose.soles[state.swingFoot].pivot==LocomotionHeelPivot) {
            const int front = state.swingFoot, back = 1-front;
            assert(pose.soles[back].pivot==LocomotionToePivot);
            if (previous.soles[front].pivot!=LocomotionHeelPivot) ++events;
            const float rear = pose.contacts[back].z;
            const float span = pose.contacts[front].z-rear;
            const float fraction = (pose.balancePoint.z-rear)/span;
            assert(span>.25f && fraction>0 && fraction<1);
            const float load = front==0 ? pose.leftLoad : 1-pose.leftLoad;
            sum += (simd_float2){fraction,load};
            ++samples;
        }
        previous = pose;
    }
    assert(events>=7 && samples>=events);
    return sum / samples;
}

static void CheckGradeResponse(int rate, int lead) {
    simd_float2 flat = CheckTransfer(0,rate,lead);
    simd_float2 up = CheckTransfer(.16f,rate,lead);
    simd_float2 down = CheckTransfer(-.16f,rate,lead);
    assert(flat.x>.35f && flat.x<.6f);
    assert(up.x>flat.x+.025f && down.x<flat.x-.025f);
    assert(up.y>flat.y && down.y<flat.y);
}

static void CheckTerrainBalance(const char *course, int rate, int lead) {
    LocomotionBipedConfig config = BipedFixture();
    config.strideLength = 1.15f;
    LocomotionBiped state = {.nextFoot=lead};
    LocomotionBipedInput input = {.grounded=true,.query=LocomotionReviewSupport,.context=(void *)course};
    bool loaded[2] = {false,false};
    bool rose = false, lowered = false;
    float previous = 0;
    for (int i=0; i<=12*rate; ++i) {
        const LocomotionReviewSample sample = LocomotionReviewAt(course,(double)i/rate);
        input.position = sample.position;
        input.yaw = sample.yaw;
        input.dt = 1.f/rate;
        LocomotionBipedAdvance(&state,&config,&input);
        const LocomotionBipedPose pose = LocomotionBipedEvaluate(&state,&config);
        assert(pose.valid && !pose.slip && LocomotionBipedSupportMask(&pose));
        assert(pose.leftLoad>=0 && pose.leftLoad<=1);
        assert(isfinite(simd_length(pose.supportPoint-pose.balancePoint)));
        if (state.stepping && state.swing>.2f && state.swing<.8f) {
            const int stance = 1-state.swingFoot;
            assert(pose.leftLoad == (stance==0 ? 1 : 0));
            assert(simd_distance(pose.supportPoint,pose.contacts[stance])<.0001f);
            if (pose.supportPoint.y>.1f && pose.pelvisOffset.z*(stance ? 1 : -1)>.005f) loaded[stance] = true;
        }
        const float elevation = input.position.y+pose.pelvisOffset.y;
        if (elevation>.16f) rose=true;
        if (rose && elevation<.02f) lowered=true;
        assert(fabsf(elevation-previous)<.09f);
        previous=elevation;
    }
    assert(loaded[0] && loaded[1] && rose && lowered);
    assert(!state.stepping && fabsf(state.leftLoad-.5f)<.0001f);
}

// MARK: - Authored motion contacts

static simd_float3 PlantPoint(const LocomotionPlantLeg *leg, LocomotionPlantPose pose, int side, bool toe) {
    LocomotionPlantRotation q=pose.legs[side];
    simd_float3 hip=pose.hips+simd_act(pose.pelvis,leg->hip);
    simd_float3 thigh=simd_act(q.upper,leg->knee), shin=simd_act(q.lower,leg->ankle);
    assert(fabsf(simd_length(thigh)-leg->upperLength)<1.e-5f);
    assert(fabsf(simd_length(shin)-leg->lowerLength)<1.e-5f);
    simd_float3 ankle=hip+thigh+shin;
    simd_float4 p=leg->probes[toe?leg->ball:leg->heel];
    return ankle+simd_mix(simd_act(q.foot,p.xyz),simd_act(q.foot,leg->toe)+simd_act(q.toe,p.xyz-leg->toe),p.w);
}

static bool PlantSlope(void *context, simd_float3 p, float yaw, uint64_t id, LocomotionSupport *surface) {
    (void)context;
    (void)yaw;
    if (p.x<0) return false;
    *surface=(LocomotionSupport){.point={p.x,.1f*p.z,p.z},.normal={0,1,-.1f},.id=id};
    return true;
}

static bool PlantStep(void *context, simd_float3 p, float yaw, uint64_t id, LocomotionSupport *surface) {
    (void)yaw;
    bool reverse=*(bool *)context;
    float height=(reverse ? p.z<.05f : p.z>=.05f) ? .12f : 0;
    *surface=(LocomotionSupport){.point={p.x,height,p.z},.normal={0,1,0},.id=id};
    return true;
}

static bool NoPlantSupport(void *context, simd_float3 p, float yaw, uint64_t id, LocomotionSupport *surface) {
    (void)context; (void)p; (void)yaw; (void)id; (void)surface;
    return false;
}

static bool FlatPlantSupport(void *context, simd_float3 p, float yaw, uint64_t id, LocomotionSupport *surface) {
    (void)context; (void)yaw;
    *surface=(LocomotionSupport){.point={p.x,0,p.z},.normal={0,1,0},.id=id};
    return true;
}

static void CheckPlantTerrain(void) {
    const simd_float4 sole[]={{-.04f,-.10f,-.06f,0},{.04f,-.10f,-.06f,0},
                              {-.04f,-.10f,.20f,.6f},{.04f,-.10f,.20f,.6f}};
    LocomotionPlantLeg legs[2];
    for (int i=0; i<2; ++i)
        assert(LocomotionPlantCalibrate(&legs[i],(simd_float3){i?-.1f:.1f,0,0},
              (simd_float3){0,-.43f,.10f},(simd_float3){0,-.43f,-.10f},
              (simd_float3){0,-.07f,.14f},sole,4));
    simd_quatf unit=simd_quaternion(0.f,(simd_float3){0,1,0});
    LocomotionPlantPose fk={.hips={0,.96f,0},.pelvis=unit,.legs={{unit,unit,unit,unit},{unit,unit,unit,unit}}};
    LocomotionPlantInput in={.grounded=true,.supportID=1,.limits={.012f,.014f,1},.dt=1.f/60,
                             .query=PlantStep};
    // A queried flat plane and the implicit plane must produce the same pose.
    LocomotionPlantState flat[2]={0};
    LocomotionPlantPose flatPose[2]={fk,fk};
    in.query=NULL;
    assert(LocomotionPlantApply(&flat[0],legs,&in,&flatPose[0]));
    in.query=FlatPlantSupport;
    assert(LocomotionPlantApply(&flat[1],legs,&in,&flatPose[1]));
    assert(simd_distance(flatPose[0].hips,flatPose[1].hips)<.000001f);
    for (int i=0; i<2; ++i) for (int k=0; k<2; ++k)
        assert(simd_distance(PlantPoint(&legs[i],flatPose[0],i,k),PlantPoint(&legs[i],flatPose[1],i,k))<.000001f);
    in.query=PlantStep;
    for (int reverse=0; reverse<2; ++reverse) {
        bool flip=reverse;
        in.context=&flip;
        LocomotionPlantState state={0};
        LocomotionPlantPose pose=fk;
        assert(LocomotionPlantApply(&state,legs,&in,&pose));
        for (int side=0; side<2; ++side) {
            simd_float3 heel=PlantPoint(&legs[side],pose,side,false);
            simd_float3 toe=PlantPoint(&legs[side],pose,side,true);
            assert(heel.y>=(reverse?.12f:0)-.00002f);
            assert(toe.y>=(reverse?0:.12f)-.00002f);
            assert(state.feet[side].blocked);
            assert(state.feet[side].locks[reverse?0:1].active);
            assert(!state.feet[side].locks[reverse?1:0].active);
        }
        // A passing foot well above the tread must retain its elevation.
        state=(LocomotionPlantState){0};
        pose=fk;
        pose.hips.y+=.4f;
        for (int i=0; i<2; ++i) for (int k=0; k<2; ++k)
            in.curves[i][k]=(LocomotionPlantMarker){.4f,2};
        assert(LocomotionPlantApply(&state,legs,&in,&pose));
        assert(PlantPoint(&legs[0],pose,0,false).y>.39f);
        for (int i=0; i<2; ++i) for (int k=0; k<2; ++k)
            in.curves[i][k]=(LocomotionPlantMarker){0};
    }
    LocomotionPlantState state={0};
    LocomotionPlantPose pose=fk;
    in.query=NoPlantSupport;
    assert(LocomotionPlantApply(&state,legs,&in,&pose));
    assert(state.feet[0].blocked && state.feet[1].blocked);
    assert(!state.feet[0].valid && !state.feet[1].valid);
}

static void CheckPlanting(int rate) {
    const simd_float4 sole[]={{-.04f,-.10f,-.06f,0},{.04f,-.10f,-.06f,0},
                              {-.04f,-.10f,.20f,.6f},{.04f,-.10f,.20f,.6f}};
    const simd_float3 knee={0,-.43f,.10f}, ankle={0,-.43f,-.10f}, toe={0,-.07f,.14f};
    LocomotionPlantLeg legs[2];
    assert(!LocomotionPlantCalibrate(legs,(simd_float3){0},knee,ankle,toe,sole,2));
    for (int i=0; i<2; ++i)
        assert(LocomotionPlantCalibrate(&legs[i],(simd_float3){i?-.1f:.1f,0,0},knee,ankle,toe,sole,4));
    simd_quatf unit=simd_quaternion(0.f,(simd_float3){0,1,0});
    LocomotionPlantPose fk={.hips={0,.96f,0},.pelvis=unit,.legs={{unit,unit,unit,unit},{unit,unit,unit,unit}}};
    LocomotionPlantInput in={.grounded=true,.supportID=1,.limits={.012f,.014f,1},.dt=1.f/rate};
    LocomotionPlantState state={0};
    LocomotionPlantPose posed=fk;
    assert(LocomotionPlantApply(&state,legs,&in,&posed));
    simd_float3 fixed[2]={PlantPoint(legs,posed,0,false),PlantPoint(legs,posed,0,true)};
    // Body travel and a small change of heading must not move either planted patch.
    for (int frame=1; frame<=rate; ++frame) {
        posed=fk;
        posed.hips.z=.02f*frame/rate;
        posed.legs[0].foot=simd_quaternion(.08f*frame/rate,(simd_float3){0,1,0});
        assert(LocomotionPlantApply(&state,legs,&in,&posed));
        for (int k=0; k<2; ++k)
            assert(simd_distance(fixed[k],PlantPoint(legs,posed,0,k))<.00002f);
    }
    // Pivot around each patch independently. An ankle or toe origin by
    // itself is not a stationary point on a rolling shoe.
    for (int k=0; k<2; ++k) {
        LocomotionPlantState roll=state;
        LocomotionPlantInput pivot=in;
        pivot.curves[0][1-k]=(LocomotionPlantMarker){.08f,2};
        posed=fk;
        posed.hips.z=.03f;
        posed.legs[0].foot=simd_quaternion(k?.3f:-.3f,(simd_float3){1,0,0});
        posed.legs[0].toe=posed.legs[0].foot;
        assert(LocomotionPlantApply(&roll,legs,&pivot,&posed));
        assert(roll.feet[0].locks[k].active && !roll.feet[0].locks[1-k].active);
        assert(simd_distance(fixed[k],PlantPoint(legs,posed,0,k))<.00002f);
        assert(PlantPoint(legs,posed,0,1-k).y>.015f);
    }

    // The following tick inherits the achieved plant even when the
    // entering sample had a vertical retargeting error.
    LocomotionPlantState land={0};
    posed=fk;
    posed.hips.y+=.028f;
    assert(LocomotionPlantApply(&land,legs,&in,&posed));
    for (int k=0; k<2; ++k)
        assert(simd_distance(land.feet[0].locks[k].anchor,PlantPoint(legs,posed,0,k))<.00002f);
    // A very straight supporting knee must keep its pole as the target
    // settles. A high, unconstrained swing follows the same pelvis.
    LocomotionPlantInput mixed=in;
    mixed.curves[1][0]=mixed.curves[1][1]=(LocomotionPlantMarker){.25f,2};
    for (int j=0; j<rate; ++j) {
        posed=fk;
        posed.hips.y+=.04f*j/rate;
        posed.legs[0].upper=simd_quaternion(atan2f(.10f,.43f),(simd_float3){1,0,0});
        posed.legs[0].lower=simd_inverse(posed.legs[0].upper);
        posed.legs[1].upper=simd_quaternion(-.9f,(simd_float3){1,0,0});
        simd_quatf swing=posed.legs[1].upper;
        assert(LocomotionPlantApply(&land,legs,&mixed,&posed));
        assert(fabsf(PlantPoint(legs,posed,0,false).y)<.00002f);
        assert(simd_act(posed.legs[0].upper,knee).z>.01f);
        assert(simd_equal(swing.vector,posed.legs[1].upper.vector));
    }

    // A changed support or timeline acquires new anchors, even when both
    // samples are quiet. A hole in the floor releases only the affected leg.
    ++in.supportID;
    fk.hips.z=.06f;
    posed=fk;
    assert(LocomotionPlantApply(&state,legs,&in,&posed));
    assert(fabsf(PlantPoint(legs,posed,0,false).z-fixed[0].z-.06f)<.00002f);
    in.dt=.3f;
    fk.hips.z=.09f;
    posed=fk;
    assert(LocomotionPlantApply(&state,legs,&in,&posed));
    assert(fabsf(PlantPoint(legs,posed,0,false).z-fixed[0].z-.09f)<.00002f);
    in.dt=1.f/rate;
    fk.hips.z+=2;
    posed=fk;
    assert(LocomotionPlantApply(&state,legs,&in,&posed));
    assert(fabsf(PlantPoint(legs,posed,0,false).z-fixed[0].z-2.09f)<.00002f);
    in.query=PlantSlope;
    posed=fk;
    posed.hips.z=0;
    assert(LocomotionPlantApply(&state,legs,&in,&posed));
    assert(state.feet[0].valid && !state.feet[1].valid);
    for (int k=0; k<2; ++k) {
        simd_float3 p=PlantPoint(legs,posed,0,k);
        assert(fabsf(p.y-.1f*p.z)<.00002f);
    }
    in.query=NULL;
    in.grounded=false;
    posed=fk;
    assert(LocomotionPlantApply(&state,legs,&in,&posed) && !state.initialized);
    assert(simd_equal(posed.hips,fk.hips));
    in.grounded=true;
    for (int i=0; i<2; ++i)
        for (int k=0; k<2; ++k) in.curves[i][k]=(LocomotionPlantMarker){.04f,2};
    assert(LocomotionPlantApply(&state,legs,&in,&posed));
    assert(!state.feet[0].locks[0].active && !state.feet[1].locks[1].active);
    assert(PlantPoint(legs,posed,0,false).y>.005f);
    posed=fk;
    in.dt=0;
    assert(!LocomotionPlantApply(&state,legs,&in,&posed));
    in.dt=1.f/rate;
    in.curves[1][1].speed=NAN;
    assert(!LocomotionPlantApply(&state,legs,&in,&posed) && simd_equal(posed.hips,fk.hips));
    in.curves[1][1].speed=0;
    in.limits.toeHeight=0;
    assert(!LocomotionPlantApply(&state,legs,&in,&posed));
}

static void CheckFacingFrame(void) {
    // Heading +π/2 sends local +Z to world +X. Camera yaw -π/2 maps W there.
    simd_quatf facing = simd_quaternion((float)M_PI_2, (simd_float3){0, 1, 0});
    simd_float3 forward = simd_act(facing, (simd_float3){0, 0, 1});
    assert(forward.x > 0.99f && fabsf(forward.y) < 1.e-4f && fabsf(forward.z) < 1.e-4f);
    float yaw = (float)-M_PI_2, forwardKey = 1;
    float stickX = -forwardKey * sinf(yaw);
    float stickZ = -forwardKey * cosf(yaw);
    assert(fabsf(stickX - 1) < 1.e-4f && fabsf(stickZ) < 1.e-4f);
    assert(fabsf(atan2f(stickX, stickZ) - (float)M_PI_2) < 1.e-4f);
}

static void CheckSteer(void) {
    const LocomotionSteerClip moves[] = {
        {0, 0, 1, 0},
        {(float)M_PI / 4, 0, 1, 0},
        {(float)M_PI / 2, 0, 1, 0},
        {3 * (float)M_PI / 4, 0, 1, 0},
        {(float)M_PI, 0, 1, 0},
        {-3 * (float)M_PI / 4, 0, 1, 0},
        {-(float)M_PI / 2, 0, 1, 0},
        {-(float)M_PI / 4, 0, 1, 0},
        {0, 0, 1, 1},
        {0, (float)M_PI / 2, 0, 0},
        {0, -(float)M_PI / 2, 0, 0},
        {0, (float)M_PI, 0, 0},
        {0, -(float)M_PI, 0, 0},
    };
    const uint8_t idle = 8, count = sizeof moves / sizeof *moves;
    // A modest aim change stays on the cycles and preserves the step phase.
    LocomotionSteer steer = {.clip = 0, .neighbor = 0, .phase = 0.40f};
    LocomotionSteerAdvance(&steer, moves, count, idle, sinf(0.30f), cosf(0.30f), 1.f / 60, 1);
    assert(steer.held == 0 && steer.clip == 0 && steer.neighbor == 1);
    assert(steer.weight > 0.2f && steer.weight < 0.8f);
    assert(fabsf(steer.phase - 0.40f - 1.f / 60) < 1.e-4f);
    assert(steer.heading > 0 && steer.heading < 0.30f);
    float aimed = steer.heading;
    LocomotionSteerAdvance(&steer, moves, count, idle, 0, 1, 1.f / 60, 1);
    assert(steer.clip == 0 && steer.weight == 0 && steer.heading < aimed);

    // Leaving idle starts the matching cycle at its first frame.
    steer = (LocomotionSteer){.clip = idle};
    LocomotionSteerAdvance(&steer, moves, count, idle, 1, 1, 1.f / 60, 2);
    assert(steer.held == 0 && steer.phase == 0 && steer.clip == 1);

    // A reversal plays the half-turn to its last frame, then commits heading.
    steer = (LocomotionSteer){.clip = 0, .phase = 0.5f};
    LocomotionSteerAdvance(&steer, moves, count, idle, 0, -1, 1.f / 60, 0.5f);
    assert(steer.held == 1 && steer.clip == 11 && steer.phase == 0 && steer.heading == 0);
    LocomotionSteerAdvance(&steer, moves, count, idle, 0, -1, 0.5f, 0.5f);
    assert(steer.held == 2 && steer.phase == 1 && steer.heading == 0);
    LocomotionSteerAdvance(&steer, moves, count, idle, 0, -1, 1.f / 60, 0.5f);
    assert(steer.held == 0 && fabsf(fabsf(steer.heading) - (float)M_PI) < 1.e-4f);
    assert(steer.phase == 0 && steer.clip == 0);

    // Releasing a cycle slows into idle without restarting the step first.
    steer = (LocomotionSteer){.clip = 2, .phase = 0.25f, .heading = 1};
    LocomotionSteerAdvance(&steer, moves, count, idle, 0, 0, 0.10f, 1);
    assert(steer.clip == 2 && steer.neighbor == idle && steer.weight > 0.2f && steer.speed < 1);
    assert(fabsf(steer.phase - 0.35f) < 1.e-4f);
    LocomotionSteerAdvance(&steer, moves, count, idle, 0, 0, 0.25f, 1);
    assert(steer.clip == idle && steer.speed == 0 && steer.phase == 0 && steer.heading == 1);

    // Stick during the stop cancels it and keeps the gait phase.
    steer = (LocomotionSteer){.clip = 0, .phase = 0.5f};
    LocomotionSteerAdvance(&steer, moves, count, idle, 0, 0, 0.05f, 1);
    assert(steer.weight > 0);
    LocomotionSteerAdvance(&steer, moves, count, idle, 0, 1, 1.f / 60, 1);
    assert(steer.clip == 0 && steer.speed == 1 && steer.release == 0);
    assert(steer.phase > 0.5f);

    // Heading +π/2 faces world +X. A stick along +X walks forward there.
    steer = (LocomotionSteer){.heading = (float)M_PI_2, .clip = idle, .neighbor = idle};
    LocomotionSteerAdvance(&steer, moves, count, idle, 1, 0, 1.f / 60, 1);
    assert(steer.held == 0 && steer.clip == 0 && steer.phase == 0);
    assert(fabsf(steer.heading - (float)M_PI_2) < 1.e-4f);
    LocomotionSteerAdvance(&steer, moves, count, idle, -1, 0, 1.f / 60, 1);
    assert(steer.held == 1 && fabsf(fabsf(moves[steer.clip].turn) - (float)M_PI) < 1.e-4f);
}

// MARK: - Clip-driven ground movement

static uint8_t *PutGroundClip(uint8_t *p, const char *name, unsigned ticks, float travel, float turn) {
    *p++=(uint8_t)strlen(name); memcpy(p,name,strlen(name)); p+=strlen(name);
    *p++=(uint8_t)ticks; *p++=0; *p++=1; *p++=2; *p++=2;
    *p++=4; memcpy(p,"Hips",4); p+=4; *p++=0;
    *p++=10; memcpy(p,"Trajectory",10); p+=10; *p++=1;
    PutFloat(p,.012f); PutFloat(p+4,.014f); PutFloat(p+8,1); p+=12;
    for (unsigned i=0; i<=ticks; ++i) {
        const float t=(float)i/ticks;
        memset(p,0,52);
        PutFloat(p+4,t*travel);
        p[26]=255; p[27]=127;
        const int y=(int)lroundf(32767*sinf(.5f*t*turn)), w=(int)lroundf(32767*cosf(.5f*t*turn));
        p[30]=(uint8_t)y; p[31]=(uint8_t)(y>>8);
        p[34]=(uint8_t)w; p[35]=(uint8_t)(w>>8);
        p+=52;
    }
    return p;
}

static void CheckGround(int rate) {
    static uint8_t bytes[16384];
    uint8_t *p=bytes;
    memcpy(p,"LCP2",4); p+=4; *p++=5;
    // Bank order carries no meaning. Roles come from the takes.
    p=PutGroundClip(p,"a",30,3,0);
    p=PutGroundClip(p,"b",40,0,(float)M_PI_2);
    p=PutGroundClip(p,"c",60,0,0);
    p=PutGroundClip(p,"d",60,1.5f,0);
    p=PutGroundClip(p,"e",40,0,-(float)M_PI_2);
    LocomotionClipBank bank={0};
    LocomotionGroundSet set={0};
    assert(LocomotionClipBankRead(&bank,bytes,(size_t)(p-bytes)));
    assert(LocomotionGroundBind(&set,&bank));
    assert(set.idle==2 && set.gaitCount==2 && set.gaits[0]==3 && set.gaits[1]==0 && set.pivotCount==2);
    assert(fabsf(set.speed[0]-1.5f)<1.e-3f && fabsf(set.speed[1]-6)<1.e-3f);

    // One stride of travel is one cycle at every blended speed.
    const float dt=1.f/rate;
    const float speeds[]={.75f,1.5f,3,6};
    for (int k=0; k<4; ++k) {
        LocomotionGround s={0};
        LocomotionGroundInput in={.speed=speeds[k],.dt=dt};
        int contacts=0;
        for (int i=0; i<4*rate; ++i) { LocomotionGroundAdvance(&s,&set,&in); contacts+=s.contacts; }
        const float cadence=contacts/8.f;
        assert(fabsf(cadence-(speeds[k]<=1.5f ? 1 : speeds[k]==3 ? 1.5f : 2))<.13f);
    }
    // The body keeps the take's own turn while controls snap round, then
    // both agree. The direction and a mirrored turn choose their own takes.
    for (int side=-1; side<=1; side+=2) {
        LocomotionGround s={0};
        LocomotionGroundInput in={.dt=dt};
        LocomotionGroundAdvance(&s,&set,&in);
        float left=side*(float)M_PI_2, body=0;
        bool pivoted=false;
        for (int i=0; i<2*rate; ++i) {
            const float step=fmaxf(-10*dt,fminf(10*dt,left));
            left-=step; in.yaw+=step; in.turn=left;
            LocomotionGroundAdvance(&s,&set,&in);
            const float now=in.yaw+s.lag;
            assert(fabsf(now-body)<4.5f*dt && (now-body)*side>-1.e-3f);
            body=now;
            if (s.pivoting) {
                pivoted=true;
                assert(set.turn[s.pivot]*side>0);
                set.support[s.pivot]=side>0;
            } else if (pivoted && s.phase!=0) assert(s.phase==(side>0 ? .58f : .08f));
        }
        assert(pivoted && !s.pivoting && fabsf(s.lag)<1.e-3f && s.pivotWeight==0);
        LocomotionGroundPose pose;
        simd_quatf q[2];
        assert(LocomotionGroundSample(&s,&set,&pose,q,2) && !LocomotionGroundSample(&s,&set,&pose,q,1));
    }
    // Without a standing take the set is incomplete.
    p=bytes+5; bytes[4]=1;
    p=PutGroundClip(p,"a",30,3,0);
    assert(LocomotionClipBankRead(&bank,bytes,(size_t)(p-bytes)) && !LocomotionGroundBind(&set,&bank));
}

// A stationary body turns under two locked shoes. They step round one at a
// time, and a set without steps keeps the original locks.
static void CheckCorrectiveSteps(int rate) {
    const simd_float3 knee={0,-.48f,0}, ankle={0,-.43f,0}, toe={0,-.03f,.13f};
    const simd_float4 sole[]={{-.04f,-.05f,-.06f,0},{.04f,-.05f,-.06f,0},{-.04f,-.05f,.17f,1},{.04f,-.05f,.17f,1}};
    const simd_quatf unit=simd_quaternion(0.f,0.f,0.f,1.f);
    LocomotionPlantLeg legs[2];
    for (int i=0; i<2; ++i)
        assert(LocomotionPlantCalibrate(&legs[i],(simd_float3){i?-.1f:.1f,0,0},knee,ankle,toe,sole,4));
    for (int enabled=0; enabled<2; ++enabled) {
        LocomotionPlantState state={0};
        LocomotionPlantInput in={.grounded=true,.supportID=1,.limits={.012f,.014f,1},.dt=1.f/rate};
        if (enabled) in.step=LocomotionPlantStepDefaults;
        int steps=0;
        bool before[2]={false,false};
        for (int i=0; i<2*rate; ++i) {
            const float turn=fminf(1,3.f*i/rate);
            const simd_quatf q=simd_mul(simd_quaternion(turn,(simd_float3){0,1,0}),unit);
            LocomotionPlantPose pose={.hips={0,.95f,0},.pelvis=q,.legs={{q,q,q,q},{q,q,q,q}}};
            assert(LocomotionPlantApply(&state,legs,&in,&pose));
            assert(!(state.feet[0].stepping && state.feet[1].stepping));
            for (int k=0; k<2; ++k) {
                steps+=state.feet[k].stepping && !before[k];
                before[k]=state.feet[k].stepping;
            }
        }
        const float twist=fmaxf(fabsf(state.feet[0].turn),fabsf(state.feet[1].turn));
        assert(enabled ? steps>=2 && twist<.5f : !steps && twist>.8f);
    }
}

// A take that swivels a nearly flat shoe must not drag it during a turn.
static void CheckPivotHold(int rate) {
    const simd_float3 knee={0,-.48f,0}, ankle={0,-.43f,0}, toe={0,-.03f,.13f};
    const simd_float4 sole[]={{-.04f,-.05f,-.06f,0},{.04f,-.05f,-.06f,0},{-.04f,-.05f,.17f,1},{.04f,-.05f,.17f,1}};
    const simd_quatf q=simd_quaternion(0.f,0.f,0.f,1.f);
    LocomotionPlantLeg legs[2];
    for (int i=0; i<2; ++i)
        assert(LocomotionPlantCalibrate(&legs[i],(simd_float3){i?-.1f:.1f,0,0},knee,ankle,toe,sole,4));
    for (int turning=0; turning<2; ++turning) {
        LocomotionPlantState state={0};
        LocomotionPlantInput in={.grounded=true,.supportID=1,.limits={.012f,.014f,1},
            .step=LocomotionPlantStepDefaults,.dt=1.f/rate,.pivot=turning};
        simd_float3 start={0}, shoe={0};
        for (int i=0; i<rate/2; ++i) {
            const float moved=fmaxf(0,(float)i/rate-.25f)*.3f;
            if (i==rate/4) {
                start=shoe;
                for (int k=0; k<2; ++k) for (int m=0; m<2; ++m) in.curves[k][m]=(LocomotionPlantMarker){.006f,1.1f};
            }
            LocomotionPlantPose pose={.hips={moved,.95f,0},.pelvis=q,.legs={{q,q,q,q},{q,q,q,q}}};
            assert(LocomotionPlantApply(&state,legs,&in,&pose));
            shoe=PlantPoint(&legs[0],pose,0,true);
        }
        const float slid=simd_distance(shoe.xz,start.xz);
        assert(turning ? slid<.002f : slid>.02f);
        in.pivot=1.1f;
        LocomotionPlantPose pose={.hips={0,.95f,0},.pelvis=q,.legs={{q,q,q,q},{q,q,q,q}}};
        assert(!LocomotionPlantApply(&state,legs,&in,&pose));
    }
}

// A shoe skims in and slows down. It stays where it touched, not one tick on.
static void CheckLanding(int rate) {
    const simd_float3 knee={0,-.48f,0}, ankle={0,-.43f,0}, toe={0,-.03f,.13f};
    const simd_float4 sole[]={{-.04f,-.05f,-.06f,0},{.04f,-.05f,-.06f,0},{-.04f,-.05f,.17f,1},{.04f,-.05f,.17f,1}};
    const simd_quatf q=simd_quaternion(0.f,0.f,0.f,1.f);
    LocomotionPlantLeg legs[2];
    for (int i=0; i<2; ++i)
        assert(LocomotionPlantCalibrate(&legs[i],(simd_float3){i?-.1f:.1f,0,0},knee,ankle,toe,sole,4));
    LocomotionPlantState state={0};
    LocomotionPlantInput in={.grounded=true,.supportID=1,.limits={.012f,.014f,1},
        .step=LocomotionPlantStepDefaults,.dt=1.f/rate};
    simd_float3 before={0};
    for (int i=0; i<12; ++i) {
        const float speed=i<10 ? .5f : .1f;
        for (int k=0; k<2; ++k) for (int m=0; m<2; ++m) in.curves[k][m]=(LocomotionPlantMarker){.002f,speed};
        LocomotionPlantPose pose={.hips={.4f*i/rate,.95f,0},.pelvis=q,.legs={{q,q,q,q},{q,q,q,q}}};
        assert(LocomotionPlantApply(&state,legs,&in,&pose));
        const simd_float3 shoe=PlantPoint(&legs[0],pose,0,true);
        assert(state.feet[0].locks[1].active==(i>=10));
        const float moved=simd_distance(shoe.xz,before.xz);
        if (i>=10) assert(moved<.0005f);
        else if (i) assert(moved>.3f/rate);
        before=shoe;
    }
}

// A shoe lands on the edge of its heel while the ankle still swings over it. The
// heel, not the ankle, decides when it is down. Then it rolls without slipping,
// even when a blend throws the pose. A heel still gliding in is never pinned.
static void CheckHeelStrike(int rate) {
    const simd_float3 knee={0,-.48f,0}, ankle={0,-.43f,0}, toe={0,-.03f,.13f};
    const simd_float4 sole[]={{-.04f,-.038f,-.07f,0},{.04f,-.038f,-.07f,0},{-.04f,-.05f,-.04f,0},{.04f,-.05f,-.04f,0},
        {-.04f,-.05f,.17f,1},{.04f,-.05f,.17f,1}};
    const simd_quatf unit=simd_quaternion(0.f,0.f,0.f,1.f);
    LocomotionPlantLeg legs[2];
    for (int i=0; i<2; ++i)
        assert(LocomotionPlantCalibrate(&legs[i],(simd_float3){i?-.1f:.1f,0,0},knee,ankle,toe,sole,6));
    enum { Lands, Thrown, Glides, Cases };
    const LocomotionPlantLeg *leg=&legs[0];
    for (int run=0; run<Cases; ++run) {
        LocomotionPlantState state={0};
        LocomotionPlantInput in={.grounded=true,.supportID=1,.limits={.012f,.014f,1},
            .step=LocomotionPlantStepDefaults,.dt=1.f/rate};
        const int touch=rate/5, end=touch+rate/10;
        simd_float3 old[LocomotionPlantProbeCount]={{0}};
        float travel=0, slid=0;
        for (int i=0; i<end; ++i) {
            const bool down=i>=touch && run!=Glides;
            const bool thrown=run==Thrown && i==end-1;
            travel+=(thrown ? 5 : down ? .3f : 1.6f)*in.dt;
            const float pitch=down ? .5f-.3f*(i-touch)/(end-touch) : .5f;
            const simd_quatf q=simd_quaternion(-pitch,(simd_float3){1,0,0});
            for (int k=0; k<2; ++k) {
                in.curves[k][0]=(LocomotionPlantMarker){down ? .015f : .030f,run==Glides ? .4f : .9f};
                in.curves[k][1]=(LocomotionPlantMarker){.080f,1.3f};
            }
            // Drive the posed heel. The ankle follows from the pitch of the shoe.
            const simd_float3 heel=simd_act(q,leg->probes[leg->heel].xyz);
            LocomotionPlantPose pose={.hips={0,.93f,travel-heel.z},.pelvis=unit,.legs={{unit,unit,q,q},{unit,unit,q,q}}};
            assert(LocomotionPlantApply(&state,legs,&in,&pose));
            const simd_float3 foot=PlantPoint(leg,pose,0,false)-simd_act(pose.legs[0].foot,leg->probes[leg->heel].xyz);
            float low=INFINITY, least=INFINITY;
            for (int j=0; j<leg->count; ++j) {
                const simd_float4 p=leg->probes[j];
                const simd_float3 point=foot+simd_mix(simd_act(pose.legs[0].foot,p.xyz),
                    simd_act(pose.legs[0].foot,leg->toe)+simd_act(pose.legs[0].toe,p.xyz-leg->toe),p.w);
                low=fminf(low,point.y);
                if (point.y<.003f && old[j].y<.003f) least=fminf(least,simd_distance(point.xz,old[j].xz));
                old[j]=point;
            }
            if (i && !down) assert(low>.003f && !state.feet[0].locks[0].active);
            if (i>touch && isfinite(least)) slid+=least;
            if (down && i>touch+1) assert(low<.003f && state.feet[0].locks[0].active);
        }
        assert(slid<.002f);
    }
}

int main(void) {
    CheckClipBank();
    CheckFacingFrame();
    CheckSteer();
    CheckPlantTerrain();
    CheckPlanting(30);
    CheckPlanting(60);
    CheckPlanting(120);
    for (int rate=30; rate<=120; rate*=2) {
        CheckGround(rate);
        CheckCorrectiveSteps(rate);
        CheckPivotHold(rate);
        CheckLanding(rate);
        CheckHeelStrike(rate);
    }
    CheckTiming();
    CheckFlow();
    CheckController(30);
    CheckController(60);
    CheckController(120);
    CheckWaypoints();
    CheckPairedGait();
    CheckAnalyticLeg();
    CheckStrideDistance();
    CheckGradeResponse(30,0);
    CheckGradeResponse(60,1);
    CheckGradeResponse(120,0);
    CheckTerrainBalance("stairs",30,0);
    CheckTerrainBalance("stairs",120,1);
    CheckTerrainBalance("ramp",60,0);
    CheckTerrainBalance("platforms",60,1);
    const uint64_t contacts30 = CheckBipedWalk(30), contacts60 = CheckBipedWalk(60), contacts120 = CheckBipedWalk(120);
    assert(contacts30 <= contacts60 + 2 && contacts60 <= contacts30 + 2);
    assert(contacts60 <= contacts120 + 2 && contacts120 <= contacts60 + 2);
    CheckExtendedBiped(30, 1.4f);
    CheckExtendedBiped(60, 2.4f);
    return 0;
}
