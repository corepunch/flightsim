#import "CityMetal.h"
#import "../src/City.h"

enum { PierLamp=10, LampModels=11 };

typedef struct {
    simd_float3 point;
    simd_int3 key;
    float distance;
    uint8_t model;
    BOOL spot;
} LCMetalEmitter;

typedef struct {
    LCMetalEmitter emitter;
    float blend;
    BOOL occupied;
} LCMetalLightSlot;

static BOOL SameEmitter(LCMetalEmitter a,LCMetalEmitter b) {
    return a.model==b.model && simd_all(a.key==b.key);
}

static BOOL ContainsEmitter(const LCMetalEmitter *emitters,NSUInteger count,LCMetalEmitter value) {
    for (NSUInteger i=0;i<count;++i) if (SameEmitter(emitters[i],value)) return YES;
    return NO;
}

static BOOL BeforeEmitter(LCMetalEmitter a,LCMetalEmitter b) {
    if (a.distance!=b.distance) return a.distance<b.distance;
    if (a.key.x!=b.key.x) return a.key.x<b.key.x;
    if (a.key.y!=b.key.y) return a.key.y<b.key.y;
    if (a.key.z!=b.key.z) return a.key.z<b.key.z;
    return a.model<b.model;
}

static int LampModel(LCFixture *fixture) {
    if (fixture.kind==LCFixturePierLight) return PierLamp;
    if (fixture.kind!=LCFixtureLamp || fixture.lamp<0 || fixture.lamp>=PierLamp) return -1;
    return (int)fixture.lamp;
}

static BOOL LampOffset(NSArray<NSURL *> *roots,int model,simd_float3 *offset) {
    static NSString *const names[LampModels]={
        @"lamp",@"lampEnclosed",@"lampFlat",@"lampCobra",@"lampBox",@"lampColonial",
        @"lampAcorn",@"lampVertical",@"lampModern",@"lampFlood",@"pierLight"
    };
    NSString *folder=model==PierLamp ? @"waterfront" : @"street-props";
    NSString *path=[[folder stringByAppendingPathComponent:names[model]] stringByAppendingPathExtension:@"hprop"];
    NSData *data=nil;
    for (NSURL *root in roots) {
        data=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:path] options:NSDataReadingMappedIfSafe error:NULL];
        if (data) break;
    }
    LCCityReader reader=LCCityRead(data);
    const void *magic=LCCityTake(&reader,4);
    if (!magic || memcmp(magic,"HPR5",4)) return NO;
    uint32_t count=LCCityWord(&reader),groups=LCCityWord(&reader);
    if (!count || count>65536 || !groups || groups>(reader.length-reader.offset)/8) return NO;
    LCCityReader slots=reader;
    LCCityTake(&reader,groups*8u);
    const uint8_t *vertices=LCCityTake(&reader,count*32u);
    if (!vertices) return NO;
    simd_float3 low={INFINITY,INFINITY,INFINITY},high=-low;
    for (uint32_t i=0;i<groups;++i) {
        uint32_t material=LCCityWord(&slots),indices=LCCityWord(&slots);
        if (!indices || indices%3 || indices>(reader.length-reader.offset)/2) return NO;
        const uint8_t *group=LCCityTake(&reader,(NSUInteger)indices*2);
        // HPR5 street/pier lamps share the cream optic in material slot 10.
        if (material!=10) continue;
        for (uint32_t j=0;j<indices;++j) {
            uint16_t index;
            memcpy(&index,group+2*j,sizeof(index));
            if (index>=count) return NO;
            simd_float3 point={0};
            memcpy(&point,vertices+32*index,3*sizeof(float));
            low=simd_min(low,point);
            high=simd_max(high,point);
        }
    }
    if (!isfinite(low.x) || !isfinite(low.y) || !isfinite(low.z) ||
        !isfinite(high.x) || !isfinite(high.y) || !isfinite(high.z)) return NO;
    *offset=(low+high)*.5f-(simd_float3){0,.06f,0};
    return YES;
}

LCMetalLampStyle LCMetalStyleForLamp(LCMetalLampKind kind) {
    const simd_float3 warm={1,230.f/255,201.f/255},linearWarm={1,.791298f,.584078f};
    switch (kind) {
        case LCMetalLampSpot:
            return (LCMetalLampStyle){warm,linearWarm,.6f,29.f,1.3f,80.f,140.f};
        case LCMetalLampTunnel:
            return (LCMetalLampStyle){{1,237.f/255,207.f/255},{1,.846873f,.623960f},1.5f,15.f,1.45f,0,0};
        case LCMetalLampHeadlight:
            return (LCMetalLampStyle){{1,.96f,.83f},{1,.911408f,.655931f},.25f,38.f,1.2f,24.f,55.f};
        case LCMetalLampOmni:
            return (LCMetalLampStyle){warm,linearWarm,.6f,19.f,1.3f,0,0};
    }
    return (LCMetalLampStyle){0};
}

void LCMetalEncodeLights(const LCMetalLampList *list,simd_float4x4 view,LCMetalLightFrame *frame) {
    *frame=(LCMetalLightFrame){0};
    frame->count=list->count;
    for (uint32_t i=0;i<list->count;++i) {
        LCMetalLamp lamp=list->lamps[i];
        LCMetalLampStyle style=LCMetalStyleForLamp(lamp.kind);
        LCMetalLocalLight *out=&frame->lights[i];
        out->pointRadius=simd_mul(view,(simd_float4){lamp.point.x,lamp.point.y,lamp.point.z,1});
        out->pointRadius.w=style.end;
        simd_float3 color=style.linearColor*(lamp.intensity*.001f);
        out->colorStart=(simd_float4){color.x,color.y,color.z,style.start};
        out->directionExponent=simd_mul(view,(simd_float4){lamp.direction.x,lamp.direction.y,lamp.direction.z,0});
        out->directionExponent.w=style.exponent;
        if (style.outer>0) out->cone=(simd_float4){cosf(style.outer*(M_PI/360)),cosf(style.inner*(M_PI/360)),1,0};
    }
}

@implementation LCMetalLights {
    LCCityMap *_city;
    uint8_t _optics[LampModels];  // Unread, unavailable, or ready.
    simd_float3 _offsets[LampModels];
    LCMetalEmitter _desired[LCMetalStreetLightLimit];
    LCMetalLightSlot _slots[LCMetalStreetLightLimit];
    NSUInteger _desiredCount;
    simd_float3 _lastEye;
    float _lastSelect,_lastTime;
    BOOL _active,_hasTime;
}

- (instancetype)initWithCity:(LCCityMap *)city {
    if (!(self=[super init])) return nil;
    _city=city;
    return self;
}

// Matches the legacy collision sampling between the eye and the light.
- (BOOL)visible:(simd_float3)point from:(simd_float3)eye {
    for (float t=.25f;t<.9f;t+=.25f) {
        simd_float3 p=simd_mix(eye,point,t);
        if ([_city blocks:p.xz radius:.08f altitude:p.y travelHeight:nil]) return NO;
    }
    return YES;
}

- (void)selectNear:(simd_float3)eye {
    LCMetalEmitter closest[LCMetalStreetLightLimit],retained[LCMetalStreetLightLimit];
    BOOL seen[LCMetalStreetLightLimit]={0};
    NSUInteger nearest=0;
    simd_int2 ij=[_city cell:eye.xz];
    LCSurveyGrid grid=_city.grid;
    for (int z=MAX(0,ij.y-1);z<=MIN((int)grid.rows-1,ij.y+1);++z) {
        for (int x=MAX(0,ij.x-1);x<=MIN((int)grid.columns-1,ij.x+1);++x) {
            NSInteger key=LCSurveyGridKey(grid,x,z);
            NSArray<LCFixture *> *groups[]={[_city fixturesForKey:key],[_city streetlightsForKey:key]};
            for (int g=0;g<2;++g) for (LCFixture *fixture in groups[g]) {
                int model=LampModel(fixture);
                if (model<0 || simd_distance_squared(fixture.position.xz,eye.xz)>70.f*70.f) continue;
                if (!_optics[model]) _optics[model]=LampOffset(_city.roots,model,&_offsets[model]) ? 2 : 1;
                if (_optics[model]!=2) continue;
                simd_float3 offset=_offsets[model];
                float c=cosf(fixture.yaw),s=sinf(fixture.yaw);
                simd_float3 point=fixture.position+fixture.scale*(simd_float3){offset.x*c+offset.z*s,offset.y,offset.z*c-offset.x*s};
                float distance=simd_distance(eye,point);
                if (distance>65 || fabsf(eye.y-point.y)>18 || ![self visible:point from:eye]) continue;
                simd_int3 positionKey={(int)lrintf(point.x*100),(int)lrintf(point.y*100),(int)lrintf(point.z*100)};
                LCMetalEmitter emitter={point,positionKey,distance,(uint8_t)model,
                                        model!=PierLamp && (model<=4 || model>=8)};
                for (NSUInteger i=0;i<LCMetalStreetLightLimit;++i) {
                    if (_slots[i].occupied && !seen[i] && SameEmitter(_slots[i].emitter,emitter)) {
                        retained[i]=emitter;
                        seen[i]=YES;
                    }
                }
                if (ContainsEmitter(closest,nearest,emitter)) continue;
                NSUInteger i=0;
                while (i<nearest && !BeforeEmitter(emitter,closest[i])) ++i;
                if (i==LCMetalStreetLightLimit) continue;
                if (nearest<LCMetalStreetLightLimit) ++nearest;
                for (NSUInteger j=nearest-1;j>i;--j) closest[j]=closest[j-1];
                closest[i]=emitter;
            }
        }
    }

    _desiredCount=0;
    if (!nearest) return;
    float cutoff=closest[nearest-1].distance+6.f;
    for (NSUInteger i=0;i<LCMetalStreetLightLimit;++i)
        if (seen[i] && retained[i].distance<=cutoff) _desired[_desiredCount++]=retained[i];
    for (NSUInteger i=0;i<nearest && _desiredCount<LCMetalStreetLightLimit;++i)
        if (!ContainsEmitter(_desired,_desiredCount,closest[i])) _desired[_desiredCount++]=closest[i];
}

- (void)updateEye:(simd_float3)eye time:(float)time strength:(float)strength lamps:(LCMetalLampList *)list {
    list->count=0;
    float dt=_hasTime ? simd_clamp(time-_lastTime,0.f,.2f) : .2f;
    _hasTime=YES;
    _lastTime=time;
    NSData *tunnel=[_city tunnelLightsNear:eye];
    if (tunnel.length || strength<=.005f) {
        if (_active) {
            memset(_slots,0,sizeof(_slots));
            _active=NO;
            _desiredCount=0;
        }
        const simd_float3 *points=tunnel.bytes;
        for (NSUInteger i=0;i<MIN((NSUInteger)4,tunnel.length/sizeof(*points));++i)
            list->lamps[list->count++]=(LCMetalLamp){points[i],{0},620.f,LCMetalLampTunnel};
        return;
    }

    BOOL cut=_active && simd_distance_squared(_lastEye,eye)>100.f*100.f;
    if (cut) memset(_slots,0,sizeof(_slots));
    BOOL initial=!_active || cut;
    _active=YES;
    if (initial || time-_lastSelect>.25f || simd_distance_squared(_lastEye,eye)>9.f) {
        [self selectNear:eye];
        _lastSelect=time;
        _lastEye=eye;
    }

    for (NSUInteger i=0;i<LCMetalStreetLightLimit;++i) {
        LCMetalLightSlot *slot=&_slots[i];
        if (!slot->occupied) continue;
        BOOL retain=ContainsEmitter(_desired,_desiredCount,slot->emitter);
        slot->blend=simd_clamp(slot->blend+(retain?1:-1)*dt*4.f,0.f,1.f);
        if (!retain && slot->blend<=0) slot->occupied=NO;
    }
    for (NSUInteger i=0;i<_desiredCount;++i) {
        NSUInteger empty=LCMetalStreetLightLimit;
        for (NSUInteger j=0;j<LCMetalStreetLightLimit;++j) {
            if (_slots[j].occupied && SameEmitter(_slots[j].emitter,_desired[i])) {
                empty=LCMetalStreetLightLimit;
                break;
            }
            if (!_slots[j].occupied && empty==LCMetalStreetLightLimit) empty=j;
        }
        if (empty<LCMetalStreetLightLimit) _slots[empty]=(LCMetalLightSlot){_desired[i],initial ? 1.f : 0.f,YES};
    }

    for (NSUInteger i=0;i<LCMetalStreetLightLimit;++i) {
        LCMetalLightSlot slot=_slots[i];
        if (!slot.occupied) continue;
        BOOL spot=slot.emitter.spot;
        float intensity=(spot ? 820.f : 525.f)*slot.blend*strength;
        if (intensity<.5f) continue;
        list->lamps[list->count++]=(LCMetalLamp){slot.emitter.point,{0,1,0},intensity,
                                               spot ? LCMetalLampSpot : LCMetalLampOmni};
    }
}
@end
