#include "../Locomotion.h"
#include <math.h>

// MARK: - Contact geometry

static const simd_float3 Up = {0, 1, 0}, Forward = {0, 0, 1};

static bool Finite(simd_float3 v) {
    return isfinite(v.x) && isfinite(v.y) && isfinite(v.z);
}

static float Smooth(float a, float b, float v) {
    float x = fmaxf(0, fminf(1, (v-a)/(b-a)));
    return x*x*(3-2*x);
}

bool LocomotionPlantCalibrate(LocomotionPlantLeg *leg, simd_float3 hip, simd_float3 knee,
                              simd_float3 ankle, simd_float3 toe, const simd_float4 *points,
                              uint32_t count) {
    if (!leg || !points || !count || !Finite(hip) || !Finite(knee) || !Finite(ankle) || !Finite(toe) ||
        simd_length(knee) < .001f || simd_length(ankle) < .001f || toe.z <= 0) return false;
    LocomotionPlantLeg result = {.hip=hip, .knee=knee, .ankle=ankle, .toe=toe,
                                .upperLength=simd_length(knee), .lowerLength=simd_length(ankle)};
    if (!isfinite(result.upperLength+result.lowerLength)) return false;
    // Keep distinct extrema of the bind sole, including lateral edges.
    // The full skin and per-influence streams never enter the solver.
    static const float pitch[] = {-.45f, -.10f, .03f, .32f, 1.25f};
    for (unsigned i=0; i<count; ++i) {
        if (!Finite(points[i].xyz) || !(points[i].w>=0 && points[i].w<=1)) return false;
    }
    for (unsigned j=0; j<sizeof(pitch)/sizeof(*pitch); ++j) {
        for (int k=-1; k<=1; ++k) {
            simd_float3 axis = {.45f*k, 1, -pitch[j]};
            unsigned best=0;
            float low=simd_dot(axis,points[0].xyz);
            for (unsigned i=1; i<count; ++i) {
                float height=simd_dot(axis,points[i].xyz);
                if (height<low) { best=i; low=height; }
            }
            unsigned i=0;
            while (i<result.count && !simd_equal(result.probes[i],points[best])) ++i;
            if (i==result.count) result.probes[result.count++]=points[best];
        }
    }
    // The projected ankle and toe joints move during roll. Pin a point
    // on the corresponding patch of the sole instead of the joint centre.
    result.heel=result.ball=result.count;
    for (uint8_t j=0; j<result.count; ++j) {
        simd_float4 p=result.probes[j];
        uint8_t *index=p.z<toe.z*.5f ? &result.heel : &result.ball;
        if (*index==result.count || p.y<result.probes[*index].y) *index=j;
    }
    if (result.heel==result.count || result.ball==result.count) return false;
    *leg=result;
    return true;
}

static float SoleHeight(const LocomotionPlantLeg *leg, LocomotionPlantRotation q,
                        simd_float3 normal) {
    // Project the plane normal into each bone's bind axes once per shoe.
    simd_float3 a=simd_act(simd_inverse(q.foot),normal);
    simd_float3 b=simd_act(simd_inverse(q.toe),normal);
    float hinge=simd_dot(a-b,leg->toe), low=INFINITY;
    for (int i=0; i<leg->count; ++i) {
        simd_float4 p=leg->probes[i];
        low=fminf(low,simd_mix(simd_dot(a,p.xyz),simd_dot(b,p.xyz)+hinge,p.w));
    }
    return low;
}

static simd_float3 Contact(simd_float4 p, simd_float3 toe, LocomotionPlantRotation q) {
    return simd_mix(simd_act(q.foot,p.xyz),simd_act(q.foot,toe)+simd_act(q.toe,p.xyz-toe),p.w);
}

// Where a sole point rested after the last solve.
static simd_float3 Rested(const LocomotionPlantFoot *state, const LocomotionPlantLeg *leg, int probe) {
    return state->last+Contact(leg->probes[probe],leg->toe,(LocomotionPlantRotation){
        .foot=state->shoe.foot,.toe=state->shoe.toe});
}

static int Lowest(const LocomotionPlantLeg *leg, LocomotionPlantRotation q, simd_float3 normal) {
    int best=0;
    float low=INFINITY;
    for (int i=0; i<leg->count; ++i) {
        float height=simd_dot(normal,Contact(leg->probes[i],leg->toe,q));
        if (height<low) { best=i; low=height; }
    }
    return best;
}

static bool Support(const LocomotionPlantInput *input, simd_float3 point, float yaw,
                    LocomotionSupport *support) {
    *support=(LocomotionSupport){.point={point.x,input->floorY,point.z},.normal=Up,.id=input->supportID};
    if (!input->query) return true;
    if (!input->query(input->context,point,yaw,input->supportID,support)) return false;
    float length=simd_length(support->normal);
    if (support->id!=input->supportID || !Finite(support->point) || !(length>0) ||
        !isfinite(length) || support->normal.y<.75f*length) return false;
    support->normal/=length;
    return true;
}

static float Gap(simd_float3 point, LocomotionSupport support) {
    return simd_dot(support.normal,point-support.point)/support.normal.y;
}

// MARK: - Pre-solve contact targets

const LocomotionPlantStep LocomotionPlantStepDefaults = {.16f, .50f, .085f, .24f};

static bool Resting(const LocomotionPlantInput *input, int side) {
    const LocomotionPlantMarker *m=input->curves[side];
    const LocomotionPlantLimits l=input->limits;
    return m[0].height<=l.ankleHeight && m[1].height<=l.toeHeight &&
        fmaxf(m[0].speed,m[1].speed)<=.28f*l.speed;
}

// Contact locks keep a shoe where it landed. After a stop or turn that place no
// longer suits the stance, so lift one shoe at a time and set it down again.
static void ChooseStep(LocomotionPlantState *state, const LocomotionPlantInput *input, float length) {
    const LocomotionPlantStep step=input->step;
    if (!(step.seconds>0) || state->feet[0].stepping || state->feet[1].stepping) return;
    int best=-1;
    float worst=1;
    for (int i=0; i<2; ++i) {
        const LocomotionPlantFoot *foot=&state->feet[i], *other=&state->feet[1-i];
        if (!foot->valid || !Resting(input,i) || !(other->locks[0].active || other->locks[1].active)) continue;
        float error=fmaxf(simd_length(foot->offset.xz)/(step.distance*length),fabsf(foot->turn)/step.turn);
        if (error>worst) { best=i; worst=error; }
    }
    if (best<0) return;
    LocomotionPlantFoot *foot=&state->feet[best];
    foot->stepping=true;
    foot->step=0;
    foot->stepOffset=foot->offset;
    foot->stepTurn=foot->turn;
    foot->stepLift=0;
}

// A stop can interrupt a swing. Carry the shoe on to the stance it now needs.
static void FinishSwing(LocomotionPlantFoot *foot, const LocomotionPlantInput *input,
                        simd_float3 ankle, float length) {
    if (!(input->step.seconds>0) || foot->stepping || !foot->placed || !Resting(input,0) || !Resting(input,1) ||
        foot->locks[0].active || foot->locks[1].active) return;
    simd_float3 rest=foot->last-ankle;
    rest.y=0;
    if (simd_length(rest)<.03f*length) return;
    foot->stepping=true;
    foot->step=.3f;
    foot->stepOffset=rest;
    foot->stepTurn=foot->turn;
    foot->stepLift=foot->lift;
}

typedef struct {
    simd_float3 hip, knee, ankle, target;
    float weight, clearance;
    bool valid, hadHeel, hadToe, separated;
} PlantTarget;

static simd_float3 Planar(simd_float3 v, simd_float3 up) {
    return v - up * simd_dot(v,up);
}

static simd_quatf FlatFrame(simd_quatf foot, simd_float3 normal) {
    simd_float3 forward=Planar(simd_act(foot,Forward),normal);
    if (simd_length_squared(forward)<1.e-6f)
        forward=simd_cross(simd_act(foot,(simd_float3){1,0,0}),normal);
    forward=simd_normalize(forward);
    return simd_quaternion((simd_float3x3){{simd_cross(normal,forward),normal,forward}});
}

static void UpdateLock(LocomotionPlantLock *lock, simd_float3 place, float height, float speed,
                       float enter, float release) {
    // Enter only on a slow, low sample. Let the contact roll out before
    // discarding the anchor, with different thresholds to avoid chatter.
    bool active=height<=(lock->active ? 1.50f : 1.f) && speed<=(lock->active ? release : enter);
    if (active && !lock->active) lock->anchor=place;
    lock->active=active;
    lock->weight=active ? (1-Smooth(.85f,1.50f,height))*(1-Smooth(release-.21f,release,speed)) : 0;
}

static PlantTarget Target(LocomotionPlantFoot *state, const LocomotionPlantLeg *leg,
                          const LocomotionPlantInput *input, int side, LocomotionPlantPose *pose) {
    LocomotionPlantRotation *q=&pose->legs[side];
    simd_float3 hip=pose->hips+simd_act(pose->pelvis,leg->hip);
    simd_float3 knee=hip+simd_act(q->upper,leg->knee);
    simd_float3 ankle=knee+simd_act(q->lower,leg->ankle);
    simd_float3 direction=simd_act(q->foot,Forward);
    float heading=atan2f(direction.x,direction.z);
    LocomotionSupport support;
    Support(input,ankle,heading,&support);
    if (!state->valid || input->supportID!=state->surface)
        *state=(LocomotionPlantFoot){.surface=input->supportID,.valid=true};

    const float length=leg->upperLength+leg->lowerLength;
    FinishSwing(state,input,ankle,length);
    const LocomotionPlantMarker *signals=input->curves[side];
    float ah=signals[0].height/input->limits.ankleHeight;
    float th=signals[1].height/input->limits.toeHeight;
    float av=signals[0].speed/input->limits.speed, tv=signals[1].speed/input->limits.speed;
    state->blocked=false;
    bool separated=false;
    if (input->query) {
        // Anchor the reference plane to the quieter contact. Unlike the
        // ankle centre, that point can be on the adjacent stair tread.
        int chosen=fmaxf(th,tv*3)<fmaxf(ah,av*3) ? leg->ball : leg->heel;
        LocomotionSupport ref, other;
        simd_float3 p=ankle+Contact(leg->probes[chosen],leg->toe,*q);
        int alternate=chosen==leg->heel ? leg->ball : leg->heel;
        bool have=Support(input,p,heading,&ref);
        simd_float3 r=ankle+Contact(leg->probes[alternate],leg->toe,*q);
        bool haveOther=Support(input,r,heading,&other);
        if (have) support=ref;
        else if (haveOther) { support=other; state->blocked=true; }
        else { *state=(LocomotionPlantFoot){.blocked=true}; return (PlantTarget){0}; }
        separated=!have || !haveOther || simd_dot(ref.normal,other.normal)<.9999f ||
            fabsf(simd_dot(other.point-ref.point,ref.normal))>.002f*length;
    }
    simd_float3 n=support.normal;
    simd_quatf flat=FlatFrame(q->foot,n);
    // A shoe lands on its heel with the toe up, and the ankle keeps swinging over
    // the heel after it has stopped. Judge that contact by the heel itself.
    const simd_float3 posed=ankle+Contact(leg->probes[leg->heel],leg->toe,*q);
    const float toeUp=simd_dot(n,ankle+Contact(leg->probes[leg->ball],leg->toe,*q)-posed);
    const bool strike=input->step.seconds>0 && state->placed && input->dt>0 && toeUp>.005f*length;
    const float glide=strike ? simd_distance(posed.xz,state->heel.xz)/(input->dt*length*input->limits.speed) : 0;
    state->heel=posed;
    float ankleDown=1-Smooth(.85f,1.75f,ah), toeDown=1-Smooth(.85f,1.75f,th);
    float ankleContact=ankleDown*(1-Smooth(.25f,1.2f,av));
    float toeContact=toeDown*(1-Smooth(.25f,1.2f,tv));
    float flatWeight=separated ? 0 : ankleContact*toeContact;
    q->foot=simd_slerp(q->foot,flat,flatWeight);
    q->toe=simd_slerp(q->toe,flat,separated ? 0 : toeContact);

    // One stationary marker permits a pivot. Two quiet markers also
    // constrain heading. A rotating toe must not pin the whole foot.
    LocomotionPlantLock *heel=&state->locks[0], *ball=&state->locks[1];
    bool hadHeel=heel->active, hadToe=ball->active;
    simd_float3 rear=Contact(leg->probes[leg->heel],leg->toe,*q);
    simd_float3 front=Contact(leg->probes[leg->ball],leg->toe,*q);
    simd_quatf prior=simd_quaternion(state->turn,n);
    simd_float3 place[2]={ankle+simd_act(prior,rear)+state->offset,ankle+simd_act(prior,front)+state->offset};
    // A shoe already down stays where it touched, not where the take is now.
    const bool landed=input->step.seconds>0 && state->placed && state->lift<.004f*length;
    const float pivot=fminf(1,4*input->pivot); // Hold until the turn has faded out.
    const bool down=landed && pivot>0;
    // A step that has reached the ground is over, even just short of its goal.
    if (landed && state->stepping && state->step>.7f) state->stepping=false;
    if (landed) for (int i=0; i<2; ++i) {
        simd_float3 rested=Rested(state,leg,i ? leg->ball : leg->heel);
        if (Gap(rested,support)<.008f*length) place[i]=rested;
    }
    // A blend or stop can throw the posed heel, but not one already struck down.
    state->struck=state->struck && heel->active;
    const float settle=state->struck ? fminf(av,glide) : glide;
    if (strike && landed && settle<=(state->struck ? 1.2f : .50f)) {
        UpdateLock(heel,place[0],0,settle,.50f,1.2f);
        state->struck=true;
        // Roll over the lowest point, from the edge of the heel to its flat.
        const int edge=Lowest(leg,*q,n);
        heel->anchor=Rested(state,leg,edge)+simd_act(prior,rear-Contact(leg->probes[edge],leg->toe,*q));
    } else {
        // In a turn on the spot, takes swivel a nearly flat shoe. Hold it until it lifts.
        UpdateLock(heel,place[0],ah,av,.28f,.36f+.44f*pivot);
    }
    // The toe joint speeds up while the shoe is still rolling over its tip.
    UpdateLock(ball,place[1],th,tv,.28f,.80f+1.2f*pivot);
    if (input->step.seconds>0) {
        // The second contact joins the first without moving it.
        simd_float3 span=simd_act(prior,front-rear);
        if (!hadHeel && heel->active && hadToe && ball->active) heel->anchor=ball->anchor-span;
        if (!hadToe && ball->active && hadHeel && heel->active) ball->anchor=heel->anchor+span;
    }
    if (input->step.seconds>0) {
        // Let go of a foothold the body has left behind, before it drags the
        // hips down, and take no other until the shoe is back under its stance.
        const float reach=simd_length(state->offset.xz)/length;
        state->lost=reach>(state->lost ? .10f : .26f);
        if (state->lost) *heel=*ball=(LocomotionPlantLock){0};
    }
    const bool step=state->stepping;
    float left=1, arc=0;
    if (step) {
        // An interrupted swing starts part way, at the height it had reached.
        const float from=state->stepLift>0 ? .3f : 0;
        state->step+=input->dt/input->step.seconds;
        float s=fmaxf(0,fminf(1,(state->step-from)/(1-from)));
        left=1-s*s*(3-2*s);
        arc=sinf((float)M_PI*s)*(1-from);
        *heel=*ball=(LocomotionPlantLock){0};
        state->stepping=s<1;
    }
    float h=heel->weight, t=ball->weight;
    float turn=step ? state->stepTurn*left : state->turn*expf(-16*(down ? state->air : 1)*input->dt);
    if (h*t>0) {
        simd_float3 from=Planar(front-rear,n);
        simd_float3 to=Planar(ball->anchor-heel->anchor,n);
        float angle=atan2f(simd_dot(n,simd_cross(from,to)),simd_dot(from,to));
        turn=simd_mix(turn,angle,fminf(h,t)*flatWeight);
    }
    state->turn=turn;
    simd_quatf yaw=simd_quaternion(turn,n);
    q->foot=simd_mul(yaw,q->foot);
    q->toe=simd_mul(yaw,q->toe);
    if (step) {
        // Peel the heel first and carry the toe through.
        simd_quatf peel=simd_quaternion(.30f*arc*left,simd_act(q->foot,(simd_float3){1,0,0}));
        q->foot=simd_mul(peel,q->foot);
        q->toe=simd_mul(peel,q->toe);
    }
    float weight=fmaxf(h,t);
    // Lose an old foothold only as fast as the shoe leaves the ground.
    const bool held=heel->active || ball->active;
    state->air=!(input->step.seconds>0) ? 1 : held ? 0 : fminf(1,state->air+input->dt/.07f);
    simd_float3 offset=step ? state->stepOffset*left : state->offset*expf(-22*state->air*input->dt);
    if (weight>0) {
        // A fully planted region takes precedence over a releasing one.
        float a=h*(1-t), b=t*(1-h);
        simd_float3 back=heel->anchor-ankle-simd_act(yaw,rear);
        simd_float3 fore=ball->anchor-ankle-simd_act(yaw,front);
        simd_float3 pinned=simd_mix(back,fore,a+b>0 ? b/(a+b) : .5f);
        pinned.y=0;
        offset=simd_mix(offset,pinned,weight);
    }
    if (input->step.seconds>0 && !step && state->placed && weight<1) {
        // A shoe near the ground moves no faster than its takes do. Whatever a
        // blend, stop or snap adds becomes an offset for a later step to clear.
        simd_float3 moved=ankle+offset-state->last;
        moved.y=0;
        float travel=simd_length(moved);
        float pace=fmaxf(state->pace,fmaxf(signals[0].speed,signals[1].speed));
        float allowed=length*input->dt*(.18f+1.6f*pace);
        if (down) allowed*=1-pivot*(1-Smooth(1.2f,2.f,fminf(ah,th)));
        if (travel>allowed) offset-=moved*((down ? 1 : 1-weight)*(1-allowed/travel));
    }
    state->pace=fmaxf(signals[0].speed,signals[1].speed);
    state->offset=offset;
    simd_float3 target=ankle+offset;
    // Clearance and anchoring are separate. A fast passing foot can be
    // very low without being a support, especially after retargeting.
    float gap=separated ? INFINITY : (simd_dot(n,target-support.point)+SoleHeight(leg,*q,n))/n.y;
    if (input->query) {
        // Each stored extremum is tested at its own horizontal location.
        // The largest penetration, if any, is the minimum legal lift.
        for (int j=0; j<leg->count; ++j) {
            simd_float3 point=target+Contact(leg->probes[j],leg->toe,*q);
            LocomotionSupport surface;
            if (Support(input,point,heading,&surface)) gap=fminf(gap,Gap(point,surface));
        }
    }
    if (!isfinite(gap)) { *state=(LocomotionPlantFoot){.blocked=true}; return (PlantTarget){0}; }
    float lift=fminf(signals[0].height,signals[1].height);
    float ratio=fmaxf(0,lift)*24;
    float clearance=.014f*length*ratio/hypotf(1,ratio)*Smooth(.4f,2.4f,fmaxf(heel->active ? 0 : glide,fminf(av,tv)));
    float contact=fmaxf(ankleContact,toeContact);
    if (step) {
        clearance=fmaxf(clearance,input->step.height*length*arc+state->stepLift*left*left);
        contact*=1-fmaxf(arc,state->stepLift>0 ? left : 0);
    } else if (input->step.seconds>0 && !held) {
        float carry=fminf(.04f*length,.6f*simd_length(offset.xz))*state->air;
        clearance=fmaxf(clearance,carry);
        contact*=1-Smooth(0,.02f*length,carry);
    }
    target.y-=gap;
    return (PlantTarget){hip,knee,ankle,target,contact,clearance,true,hadHeel,hadToe,separated};
}

// MARK: - Reach and pose correction

// Ease into the reach boundary so a near-straight knee does not snap.
static float SoftMinimum(float a, float b, float width) {
    float x=fmaxf(0,width-fabsf(a-b));
    return fminf(a,b)-x*x/(4*width);
}

static simd_float3 FitLeg(LocomotionPlantFoot *state, const LocomotionPlantLeg *leg,
                   const PlantTarget *p, float height, LocomotionPlantRotation *q, bool *reached) {
    simd_float3 hip=p->hip+Up*height;
    simd_float3 target=p->target;
    // Ease a free swing away from the floor before it can hit a hard
    // clearance limit. Fully weighted supports remain on the contact plane.
    float size=leg->upperLength+leg->lowerLength;
    float swing=1-p->weight;
    if (swing>0) target.y-=swing*SoftMinimum(target.y-p->ankle.y-height,-p->clearance,.026f*size*swing);
    if (simd_distance_squared(target,p->ankle+Up*height)<1.e-12f) { *reached=true; return target; }
    simd_float3 oldUpper=p->knee-p->hip, oldLower=p->ankle-p->knee;
    simd_float3 axis=p->ankle-p->hip;
    simd_float3 pole=simd_length_squared(axis)>1.e-10f ?
        Planar(oldUpper,simd_normalize(axis)) : state->bend;
    if (simd_length_squared(pole)<.0001f*size*size) {
        pole=state->bend;
        if (simd_length_squared(pole)<.1f) pole=simd_act(q->foot,Forward);
    }
    LocomotionLegSolution fit=LocomotionSolveLeg(hip,target,leg->upperLength,leg->lowerLength,
                                                pole,state->bend);
    *reached=fit.reached;
    state->bend=fit.bend;
    // Minimal world-space swings retain the authored twists.
    simd_float3 upper=fit.pose.knee-hip, lower=fit.pose.foot-fit.pose.knee;
    q->upper=simd_mul(simd_quaternion(simd_normalize(oldUpper),simd_normalize(upper)),q->upper);
    q->lower=simd_mul(simd_quaternion(simd_normalize(oldLower),simd_normalize(lower)),q->lower);
    return fit.reached ? target : fit.pose.foot;
}

// MARK: - Post-solve contact history

static void Remember(LocomotionPlantFoot *state, const LocomotionPlantLeg *leg,
                     const PlantTarget *p, simd_float3 ankle, LocomotionPlantRotation q,
                     const LocomotionPlantInput *input) {
    // Capture a new or partly released plant at the achieved pose. Otherwise
    // the next tick can pull a rotating shoe back to a discarded pivot.
    LocomotionPlantLock *heel=&state->locks[0], *ball=&state->locks[1];
    if (p->separated) {
        simd_float3 direction=simd_act(q.foot,Forward);
        float heading=atan2f(direction.x,direction.z);
        for (int i=0; i<2; ++i) {
            LocomotionPlantLock *lock=&state->locks[i];
            if (!lock->active) continue;
            simd_float3 point=ankle+Contact(leg->probes[i?leg->ball:leg->heel],leg->toe,q);
            LocomotionSupport support;
            if (!Support(input,point,heading,&support) || fabsf(Gap(point,support))>.002f*(leg->upperLength+leg->lowerLength)) {
                *lock=(LocomotionPlantLock){0};
                state->blocked=true;
            }
        }
    }
    state->last=ankle;
    state->shoe=(LocomotionPlantShoe){q.foot,q.toe};
    state->lift=fmaxf(0,ankle.y-p->target.y);
    state->placed=true;
    bool clipped=simd_distance_squared(ankle.xz,p->target.xz)>1.e-10f;
    if (clipped) state->offset=Planar(ankle-p->ankle,Up);
    if (heel->active && (!p->hadHeel || heel->weight<1 || clipped))
        heel->anchor=ankle+Contact(leg->probes[leg->heel],leg->toe,q);
    if (ball->active && (!p->hadToe || ball->weight<1 || clipped))
        ball->anchor=ankle+Contact(leg->probes[leg->ball],leg->toe,q);
}

static bool Unit(simd_quatf q) {
    return fabsf(simd_length_squared(q.vector)-1)<.001f;
}

bool LocomotionPlantApply(LocomotionPlantState *state, const LocomotionPlantLeg legs[2],
                          const LocomotionPlantInput *input, LocomotionPlantPose *pose) {
    if (!state || !legs || !input || !pose || !(input->dt>=0) || !isfinite(input->dt) ||
        !Finite(pose->hips) || !isfinite(input->floorY) || !(input->pivot>=0 && input->pivot<=1)) return false;
    if (!input->grounded) {
        *state=(LocomotionPlantState){0};
        return true;
    }
    LocomotionPlantLimits limits=input->limits;
    if ((input->dt==0 && state->initialized) || !Unit(pose->pelvis) ||
        !(limits.ankleHeight>0 && limits.toeHeight>0 && limits.speed>0) ||
        !isfinite(limits.ankleHeight+limits.toeHeight+limits.speed)) return false;
    for (int i=0; i<2; ++i) {
        LocomotionPlantRotation q=pose->legs[i];
        if (legs[i].count>LocomotionPlantProbeCount || legs[i].heel>=legs[i].count ||
            legs[i].ball>=legs[i].count || !Unit(q.upper) || !Unit(q.lower) ||
            !Unit(q.foot) || !Unit(q.toe)) return false;
        for (int k=0; k<2; ++k) {
            LocomotionPlantMarker m=input->curves[i][k];
            if (!isfinite(m.height) || !isfinite(m.speed) || m.speed<0) return false;
        }
    }
    float length=.5f*(legs[0].upperLength+legs[0].lowerLength+legs[1].upperLength+legs[1].lowerLength);
    if (!state->initialized || input->dt>.15f || simd_distance(pose->hips,state->previousHips)>.5f*length)
        *state=(LocomotionPlantState){0};
    state->previousHips=pose->hips;

    ChooseStep(state,input,length);
    PlantTarget goals[2];
    float sum=0, weights=0, reach=INFINITY;
    for (int i=0; i<2; ++i) {
        PlantTarget p=goals[i]=Target(&state->feet[i],&legs[i],input,i,pose);
        if (!p.valid) continue;
        sum+=(p.target.y-p.ankle.y)*p.weight;
        weights+=p.weight;
        if (p.weight<=0) continue;
        float span=legs[i].upperLength+legs[i].lowerLength;
        float horizontal=simd_length_squared((p.target-p.hip).xz);
        float maxHeight=sqrtf(fmaxf(0,span*span-horizontal));
        // The unweighted fraction will move with the hips. Only the
        // planted fraction constrains their maximum elevation. Reserve
        // a little bend at full load to avoid flipping through extension.
        float slack=maxHeight-(p.hip.y-p.ankle.y);
        float rise=slack>0 ? slack/p.weight : slack;
        reach=fminf(reach,p.target.y-p.ankle.y+rise-.004f*span*p.weight);
    }
    if (!goals[0].valid && !goals[1].valid) {
        bool blocked[2]={state->feet[0].blocked,state->feet[1].blocked};
        *state=(LocomotionPlantState){0};
        for (int i=0; i<2; ++i) state->feet[i].blocked=blocked[i];
        return true;
    }
    float desired=sum/fmaxf(1,weights);
    float alpha=state->initialized ? 1-expf(-14*input->dt) : 1;
    // Relax the knee as the support approaches full extension. Filter
    // this bias together with the requested shift, respecting hard reach.
    float relaxed=SoftMinimum(desired,reach,.034f*length);
    float height=fminf(reach,simd_mix(state->hipsDelta,relaxed,alpha));
    state->hipsDelta=height;
    state->initialized=true;
    pose->hips.y+=height;
    for (int i=0; i<2; ++i) {
        if (!goals[i].valid) continue;
        bool reached;
        simd_float3 ankle=FitLeg(&state->feet[i],&legs[i],&goals[i],height,&pose->legs[i],&reached);
        if (!reached) {
            state->feet[i].blocked=true;
            for (int k=0; k<2; ++k) state->feet[i].locks[k]=(LocomotionPlantLock){0};
        }
        Remember(&state->feet[i],&legs[i],&goals[i],ankle,pose->legs[i],input);
    }
    return true;
}
