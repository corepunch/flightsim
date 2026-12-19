#import "BreachEffects.h"
#import "BreachDebris.h"
#import "Render.h"

enum { TraceCount = 56, FlashCount = 40, EnemyPulse = BreachWeaponCount, ShotStyleCount, BlastPoolCount=12 };

typedef struct {
    simd_float3 start, end;
    float length, travel, age;
    float streak, width, linger;
    BreachWeapon weapon;
    BOOL active, hitCover, primary;
} TraceMotion;

typedef struct {
    BreachEffectLight light;
    float age, duration;
} BreachEffectBlast;

typedef struct {
    SCNNode *node;
    TraceMotion motion;
} BreachTrace;

typedef struct {
    SCNNode *node;
    float remaining, duration, size;
} BreachFlash;

typedef struct {
    SCNGeometry *core, *glow;
    SCNMaterial *flash, *halo;
} ShotStyle;

static simd_float3 RGB(uint32_t color) {
    return (simd_float3){color >> 16 & 255, color >> 8 & 255, color & 255} / 255.f;
}

static SCNGeometry *BoltLayer(simd_float3 tint) {
    SCNPlane *plane = [SCNPlane planeWithWidth:1 height:1];
    plane.firstMaterial = [Effects boltMaterialWithTint:tint];
    return plane;
}

static ShotStyle MakeShotStyle(simd_float3 tint) {
    return (ShotStyle){
        BoltLayer(simd_mix(tint, (simd_float3){1, 1, 1}, .75f) * 1.35f),
        BoltLayer(tint * .8f),
        [Effects additiveTextureMaterial:@"star_06" tint:simd_mix(tint, (simd_float3){1, 1, 1}, .5f) * 1.4f],
        [Effects additiveTextureMaterial:@"flare_01" tint:tint],
    };
}

static SCNNode *StreakNode(void) {
    SCNNode *node = [SCNNode node];
    SCNNode *glow = [SCNNode node], *core = [SCNNode node];
    glow.castsShadow = core.castsShadow = NO;
    glow.renderingOrder = 71;
    core.renderingOrder = 72;
    core.simdScale = (simd_float3){.32f, 1, 1};
    [node addChildNode:glow];
    [node addChildNode:core];
    return node;
}

static void StyleStreak(SCNNode *node, ShotStyle style) {
    node.childNodes[0].geometry = style.glow;
    node.childNodes[1].geometry = style.core;
}

// Align the long axis with the shot and turn around it to face the camera.
static void PlaceStreak(SCNNode *node, simd_float3 start, simd_float3 end, float width, simd_float3 camera) {
    const simd_float3 delta = end - start;
    const float length = simd_length(delta);
    node.hidden = length < .015f;
    if (node.hidden) return;
    const simd_float3 axis = delta / length;
    const simd_float3 center = (start + end) * .5f;
    simd_float3 right = simd_cross(axis, camera - center);
    if (simd_length_squared(right) < 1e-5f) {
        const simd_float3 up = fabsf(axis.y) < .9f ? (simd_float3){0, 1, 0} : (simd_float3){1, 0, 0};
        right = simd_cross(axis, up);
    }
    right = simd_normalize(right);
    node.simdOrientation = simd_quaternion(simd_matrix(right, axis, simd_cross(right, axis)));
    node.simdPosition = center;
    node.simdScale = (simd_float3){width, length, 1};
}

@implementation BreachEffects {
    Effects *_effects;
    SCNNode *_root, *_billows;
    BreachDebris *_debris;
    ShotStyle _styles[ShotStyleCount];
    BreachTrace _traces[TraceCount];
    BreachFlash _flashes[FlashCount];
    NSUInteger _nextTrace, _nextFlash, _nextBlast;
    BreachEffectBlast _blasts[BlastPoolCount];
}

- (instancetype)initWithParent:(SCNNode *)parent effects:(Effects *)effects collision:(BreachCollision *)collision {
    if ((self = [super init])) {
        _effects = effects;
        _root = [SCNNode node];
        _billows = [SCNNode node];
        [_root addChildNode:_billows];
        [parent addChildNode:_root];
        _debris = [[BreachDebris alloc] initWithParent:_root collision:collision];

        for (int i = 0; i < BreachWeaponCount; ++i)
            _styles[i] = MakeShotStyle(RGB(BreachWeapons[i].color));
        _styles[EnemyPulse] = MakeShotStyle(RGB(0xff8750));
        for (int i = 0; i < TraceCount; ++i) {
            _traces[i].node = StreakNode();
            _traces[i].node.hidden = YES;
            [_root addChildNode:_traces[i].node];
        }
        for (int i = 0; i < FlashCount; ++i) {
            SCNNode *node = [SCNNode nodeWithGeometry:[SCNPlane planeWithWidth:1 height:1]];
            node.constraints = @[[SCNBillboardConstraint billboardConstraint]];
            node.renderingOrder = 83;
            node.hidden = YES;
            node.castsShadow = NO;
            [_root addChildNode:node];
            _flashes[i].node = node;
        }
    }
    return self;
}

- (void)reset {
    for (int i = 0; i < TraceCount; ++i) {
        _traces[i].motion = (TraceMotion){0};
        _traces[i].node.hidden = YES;
    }
    for (int i = 0; i < FlashCount; ++i) {
        _flashes[i].remaining = 0;
        _flashes[i].node.hidden = YES;
    }
    for (SCNNode *node in _billows.childNodes) [node removeFromParentNode];
    [_debris reset];
    _nextTrace = _nextFlash = _nextBlast = 0;
    memset(_blasts,0,sizeof(_blasts));
}

- (void)flashAt:(simd_float3)point material:(SCNMaterial *)material size:(float)size duration:(float)duration {
    BreachFlash *flash = &_flashes[_nextFlash++ % FlashCount];
    flash->remaining = flash->duration = duration;
    flash->size = size;
    SCNNode *node = flash->node;
    node.geometry.firstMaterial = material;
    node.simdPosition = point;
    node.simdScale = simd_make_float3(size, size, size);
    node.opacity = 1;
    node.hidden = NO;
}

- (void)fire:(const BreachEvent *)shot fromMuzzle:(simd_float3)muzzle {
    const BreachWeapon weapon = shot->weapon;
    const ShotStyle style = _styles[weapon];
    const simd_float3 origin = {shot->x, 1.15f, shot->z};
    const simd_float3 start = simd_distance(origin, muzzle) < 1.9f ? muzzle : origin;
    [self flashAt:start material:style.flash size:weapon == BreachScatter ? .95f : .76f duration:.072f];
    [self flashAt:start material:style.halo size:1.12f duration:.095f];

    BOOL primary=YES;
    for (int i = 0; i < shot->segmentCount; ++i) {
        const BreachSegment segment = shot->segments[i];
        const simd_float3 end = {segment.endX, start.y, segment.endZ};
        const simd_float3 fired = {segment.endX - segment.x, 0, segment.endZ - segment.z};
        const float length = simd_distance(start, end);
        if (length < .10f || simd_dot(end - start, fired) <= 0) {
            if (segment.hitCover) [self impactAt:end weapon:weapon];
            continue;
        }
        BreachTrace *trace = &_traces[_nextTrace++ % TraceCount];
        trace->motion = (TraceMotion){
            .start = start, .end = end, .length = length,
            .travel = fmaxf(.045f, fminf(.16f, length / 155.f)),
            .streak = weapon == BreachArc ? length : weapon == BreachScatter ? 1.05f : 1.85f,
            .width = weapon == BreachArc ? .27f : weapon == BreachScatter ? .16f : .25f,
            .linger = weapon == BreachArc ? .08f : .042f,
            .weapon = weapon, .active = YES, .hitCover = segment.hitCover, .primary = primary,
        };
        primary=NO;
        StyleStreak(trace->node, style);
        trace->node.opacity = 1;
        trace->node.hidden = YES;
    }
}

- (void)enemyFlashAt:(simd_float3)point direction:(simd_float3)direction {
    [self flashAt:point + direction * .48f material:_styles[EnemyPulse].flash size:.72f duration:.10f];
}

- (void)impactAt:(simd_float3)point style:(ShotStyle)style {
    [self flashAt:point material:style.flash size:.60f duration:.095f];
    [self flashAt:point material:style.halo size:.9f duration:.14f];
}

- (void)impactAt:(simd_float3)point weapon:(BreachWeapon)weapon {
    [self impactAt:point style:_styles[weapon]];
}

- (void)enemyImpactAt:(simd_float3)point {
    [self impactAt:point style:_styles[EnemyPulse]];
}

- (void)burstAt:(simd_float3)point enemy:(BreachEnemyKind)kind {
    const float diameter = kind == BreachTitanKind ? 3.8f : kind == BreachSentry ? 2.45f : 1.85f;
    const float duration = kind == BreachTitanKind ? .95f : .73f;
    [self flashAt:point material:_styles[BreachPulse].halo size:diameter*.74f duration:.13f];
    const simd_float3 center = point + (simd_float3){0, diameter * .15f, 0};
    [_effects explosionBillowAt:center parent:_billows diameter:diameter duration:duration];
    if (self.worldLighting) {
        BreachEffectLight light={.position=center,.color=BreachLightRGB(0xff9a55),
                                  .radius=3.4f+diameter*.75f,.energy=1.75f+diameter*.41f};
        _blasts[_nextBlast++%BlastPoolCount]=(BreachEffectBlast){.light=light,.duration=kind==BreachTitanKind ? .49f : .38f};
    }
    [_debris burstAt:point enemy:kind];
}

- (SCNNode *)makeEnemyPulse {
    SCNNode *node = StreakNode();
    StyleStreak(node, _styles[EnemyPulse]);
    return node;
}

- (void)poseEnemyPulse:(SCNNode *)node position:(simd_float3)point
               velocity:(simd_float3)velocity camera:(simd_float3)camera {
    const simd_float3 tail = point - simd_normalize(velocity) * .85f;
    PlaceStreak(node, tail, point, .42f, camera);
}

static void PickLight(BreachEffectLight light, simd_float3 focus,
                      BreachEffectLight *out, float *scores, NSUInteger slots) {
    float score=BreachLightRelevance(light,focus);
    for (NSUInteger i=0;i<slots && score>0;++i) {
        if (score<=scores[i]) continue;
        BreachEffectLight previous=out[i];
        float previousScore=scores[i];
        out[i]=light;
        scores[i]=score;
        light=previous;
        score=previousScore;
    }
}

- (NSUInteger)readLightsForGame:(const BreachGame *)game near:(simd_float3)focus
                            out:(BreachEffectLight *)lights {
    memset(lights,0,BreachEffectLightLimit*sizeof(*lights));
    if (!self.worldLighting) return 0;
    float scores[BreachEffectLightLimit]={0};
    for (NSUInteger i=0;i<BlastPoolCount;++i) {
        const BreachEffectBlast b=_blasts[i];
        if (b.duration<=0 || b.age>=b.duration) continue;
        const float envelope=1-b.age/b.duration;
        BreachEffectLight e=b.light;
        e.energy*=envelope*envelope;
        PickLight(e,focus,lights,scores,BreachEffectBlastLimit);
    }
    NSUInteger reserved=0;
    while (reserved<BreachEffectBlastLimit && scores[reserved]>0) ++reserved;
    BreachEffectLight *out=lights+reserved;
    float *priority=scores+reserved;
    const NSUInteger slots=BreachEffectLightLimit-reserved;
    const float radii[]={3.4f,2.7f,4.4f}, energy[]={.78f,.65f,1.02f};
    for (NSUInteger i=0;i<TraceCount;++i) {
        const TraceMotion t=_traces[i].motion;
        if (!t.active || !t.primary) continue;
        const float head=fminf(1,t.age/t.travel);
        const float decay=1-fmaxf(0,t.age-t.travel)/t.linger;
        BreachEffectLight e={.position=simd_mix(t.start,t.end,head),
                             .color=BreachLightRGB(BreachWeapons[t.weapon].color),
                             .radius=radii[t.weapon],.energy=energy[t.weapon]*decay};
        PickLight(e,focus,out,priority,slots);
    }
    for (int i=0;i<game->projectileCount;++i) {
        const BreachProjectile *p=&game->projectiles[i];
        BreachEffectLight e={.position={p->x,.95f,p->z},.color=BreachLightRGB(0xff8750),
                             .radius=3.2f,.energy=.68f};
        PickLight(e,focus,out,priority,slots);
    }
    NSUInteger count=reserved;
    while (count<BreachEffectLightLimit && scores[count]>0) ++count;
    return count;
}

- (void)advance:(float)dt camera:(simd_float3)camera {
    [_debris advance:dt];
    if (self.worldLighting)
        for (NSUInteger i=0;i<BlastPoolCount;++i)
            if (_blasts[i].age<_blasts[i].duration) _blasts[i].age+=dt;
    for (int i = 0; i < FlashCount; ++i) {
        BreachFlash *flash = &_flashes[i];
        if (flash->remaining <= 0) continue;
        flash->remaining = fmaxf(0, flash->remaining - dt);
        const float fraction = flash->remaining / flash->duration;
        flash->node.hidden = fraction == 0;
        flash->node.opacity = fraction;
        const float size = flash->size * (1.35f - .35f * fraction);
        flash->node.simdScale = simd_make_float3(size, size, size);
    }
    for (int i = 0; i < TraceCount; ++i) {
        BreachTrace *trace = &_traces[i];
        TraceMotion *move = &trace->motion;
        if (!move->active) continue;
        const float old = move->age;
        move->age += dt;
        if (move->hitCover && old < move->travel && move->age >= move->travel)
            [self impactAt:move->end weapon:move->weapon];
        const float after = fmaxf(0, move->age - move->travel);
        if (after >= move->linger) {
            move->active = NO;
            trace->node.hidden = YES;
            continue;
        }
        const float head = fminf(1, move->age / move->travel);
        const float tail = fmaxf(0, head - move->streak / move->length);
        const simd_float3 delta = move->end - move->start;
        PlaceStreak(trace->node, move->start + tail*delta, move->start + head*delta, move->width, camera);
        trace->node.opacity = 1 - after / move->linger;
    }
}
@end
