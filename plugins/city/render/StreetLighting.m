#import "../../mesh/packed/SceneStatic.h"
#import "CityRender.h"
#import "../src/City.h"

static const NSUInteger LampBudget=6;

NSString *LCStreetLampModel(LCFixture *fixture) {
    if (fixture.kind==LCFixturePierLight) return @"pierLight";
    if (fixture.kind!=LCFixtureLamp) return nil;
    static NSArray<NSString *> *names;
    static dispatch_once_t once;
    dispatch_once(&once,^{ names=@[@"lamp",@"lampEnclosed",@"lampFlat",@"lampCobra",@"lampBox",@"lampColonial",
                                   @"lampAcorn",@"lampVertical",@"lampModern",@"lampFlood"]; });
    return fixture.lamp>=0 && fixture.lamp<(NSInteger)names.count ? names[fixture.lamp] : nil;
}

// Measure the actual emissive mesh, not a guessed mast height. The HPR kit
// keeps the cream optic slot separate from its photographed metal housing.
static BOOL LampOffset(SCNGeometry *mesh,simd_float3 *offset) {
    SCNGeometrySource *positions=[mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    MeshStaticPropStream *stream=MeshStaticPropData(mesh);if(!stream)return NO;
    simd_float3 low={INFINITY,INFINITY,INFINITY},high=-low;
    for (NSInteger i=0;i<mesh.geometryElementCount;i++) {
        if (![mesh.materials[i].name isEqualToString:@"lampLens"]) continue;
        SCNGeometryElement *e=[mesh geometryElementAtIndex:i];
        for (NSInteger j=0;j<e.primitiveCount*3;j++) {
            uint32_t index=0;
            if (e.bytesPerIndex!=2 && e.bytesPerIndex!=4) return NO;
            memcpy(&index,(const uint8_t *)e.data.bytes+j*e.bytesPerIndex,e.bytesPerIndex);
            if (index>=(uint32_t)positions.vectorCount) return NO;
            simd_float3 p=[stream point:index];low=simd_min(low,p);high=simd_max(high,p);
        }
    }
    if (!isfinite(low.x)) return NO;
    *offset=(low+high)*.5f-(simd_float3){0,.06f,0};
    return YES;
}

@interface LCStreetEmitter : NSObject
@property(nonatomic,copy) NSString *identifier;
@property(nonatomic) simd_float3 point;
@property(nonatomic) float distance;
@property(nonatomic) BOOL spot;
@end
@implementation LCStreetEmitter
@end

@interface LCStreetLightSlot : NSObject
@property(nonatomic,strong) SCNNode *node;
@property(nonatomic,strong,nullable) LCStreetEmitter *emitter;
@property(nonatomic) float blend;
@end
@implementation LCStreetLightSlot
@end

@implementation LCStreetLighting {
    LCCityPropLibrary *_props;
    LCCityMap *_city;
    SCNNode *_parent;
    NSMutableDictionary<NSString *,NSData *> *_offsets;
    NSMutableSet<NSString *> *_missing;
    NSMutableArray<LCStreetLightSlot *> *_slots;
    NSArray<LCStreetEmitter *> *_desired;
    simd_float3 _lastEye;
    float _lastSelect,_lastTime;
    BOOL _active,_hasTime;
}

- (instancetype)initWithCity:(LCCityMap *)city parent:(SCNNode *)parent {
    return [self initWithCity:city parent:parent props:[[LCCityPropLibrary alloc]initWithRoots:city.roots device:MTLCreateSystemDefaultDevice()]];
}
- (instancetype)initWithCity:(LCCityMap *)city parent:(SCNNode *)parent props:(LCCityPropLibrary *)props {
    if (!props || !(self=[super init])) return nil;
    _props=props;
    _city=city;_parent=parent;_offsets=[NSMutableDictionary dictionary];_missing=[NSMutableSet set];
    _slots=[NSMutableArray arrayWithCapacity:LampBudget];_desired=@[];
    return self;
}

- (BOOL)offsetForModel:(NSString *)model value:(simd_float3 *)point {
    NSData *stored=_offsets[model];
    if (stored) { memcpy(point,stored.bytes,sizeof(*point));return YES; }
    if ([_missing containsObject:model]) return NO;
    if (!LampOffset([_props model:model],point)) { [_missing addObject:model];return NO; }
    _offsets[model]=[NSData dataWithBytes:point length:sizeof(*point)];return YES;
}

- (BOOL)visible:(simd_float3)point from:(simd_float3)eye {
    for (float t=.25f;t<.9f;t+=.25f) {
        simd_float3 p=simd_mix(eye,point,t);
        if ([_city blocks:p.xz radius:.08f altitude:p.y travelHeight:nil]) return NO;
    }
    return YES;
}

- (NSArray<LCStreetEmitter *> *)nearEye:(simd_float3)eye {
    NSMutableDictionary<NSString *,LCStreetEmitter *> *found=[NSMutableDictionary dictionary];
    simd_int2 ij=[_city cell:eye.xz];LCSurveyGrid grid=_city.grid;
    for (int z=MAX(0,ij.y-1);z<=MIN((int)grid.rows-1,ij.y+1);z++) {
        for (int x=MAX(0,ij.x-1);x<=MIN((int)grid.columns-1,ij.x+1);x++) {
            NSInteger key=LCSurveyGridKey(grid,x,z);
            NSArray<LCFixture *> *fixtures=[[_city fixturesForKey:key] arrayByAddingObjectsFromArray:[_city streetlightsForKey:key]];
            for (LCFixture *f in fixtures) {
                NSString *model=LCStreetLampModel(f);
                if (!model || simd_distance_squared(f.position.xz,eye.xz)>70.f*70.f) continue;
                simd_float3 offset;
                if (![self offsetForModel:model value:&offset]) continue;
                float c=cosf(f.yaw),s=sinf(f.yaw);
                simd_float3 p=f.position+f.scale*(simd_float3){offset.x*c+offset.z*s,offset.y,offset.z*c-offset.x*s};
                float distance=simd_distance(eye,p);
                if (distance>65 || fabsf(eye.y-p.y)>18 || ![self visible:p from:eye]) continue;
                NSString *identifier=[NSString stringWithFormat:@"%.2f/%.2f/%.2f/%@",p.x,p.y,p.z,model];
                if (found[identifier]) continue;
                LCStreetEmitter *entry=[LCStreetEmitter new];entry.identifier=identifier;entry.point=p;entry.distance=distance;
                entry.spot=f.kind==LCFixtureLamp && (f.lamp<=4 || f.lamp>=8);
                found[identifier]=entry;
            }
        }
    }
    NSArray *sorted=[found.allValues sortedArrayUsingComparator:^NSComparisonResult(LCStreetEmitter *a,LCStreetEmitter *b) {
        if (a.distance!=b.distance) return a.distance<b.distance ? NSOrderedAscending : NSOrderedDescending;
        return [a.identifier compare:b.identifier];
    }];
    NSMutableArray *result=[NSMutableArray arrayWithCapacity:LampBudget];NSMutableSet *chosen=[NSMutableSet set];
    float cutoff=sorted.count ? ((LCStreetEmitter *)sorted[MIN(LampBudget,sorted.count)-1]).distance : 0;
    // Keep an already lit fixture when another is only marginally closer;
    // deterministic identifiers and six reserved seats prevent camera jitter.
    for (LCStreetLightSlot *slot in _slots) {
        LCStreetEmitter *entry=slot.emitter ? found[slot.emitter.identifier] : nil;
        if (!entry || entry.distance>cutoff+6.f || result.count>=LampBudget) continue;
        [chosen addObject:entry.identifier];[result addObject:entry];
    }
    for (LCStreetEmitter *entry in sorted) {
        if (result.count>=LampBudget) break;
        if ([chosen containsObject:entry.identifier]) continue;
        [chosen addObject:entry.identifier];[result addObject:entry];
    }
    return result;
}

- (LCStreetLightSlot *)newSlot {
    LCStreetLightSlot *slot=[LCStreetLightSlot new];SCNNode *node=[SCNNode node];node.name=@"CityMap:street-light";
    node.light=[SCNLight light];node.light.type=SCNLightTypeOmni;node.light.castsShadow=NO;
    node.light.color=LCCityPaint(0xffe6c9,1);node.light.intensity=0;node.hidden=YES;
    node.light.attenuationStartDistance=.6f;node.light.attenuationFalloffExponent=1.3f;
    slot.node=node;[_parent addChildNode:node];[_slots addObject:slot];return slot;
}

- (void)assign:(LCStreetEmitter *)emitter to:(LCStreetLightSlot *)slot initial:(BOOL)initial {
    // This is reached only once the old emitter's brightness is zero.
    slot.emitter=emitter;slot.blend=initial?1:0;slot.node.simdPosition=emitter.point;
    SCNLight *light=slot.node.light;
    light.type=emitter.spot ? SCNLightTypeSpot : SCNLightTypeOmni;
    light.attenuationEndDistance=emitter.spot ? 29.f : 19.f;
    light.spotInnerAngle=80;light.spotOuterAngle=140;
    slot.node.eulerAngles=SCNVector3Make(-M_PI_2,0,0);
}

- (void)updateEye:(simd_float3)eye time:(float)time strength:(float)strength {
    float dt=_hasTime ? simd_clamp(time-_lastTime,0,.2f) : .2f;
    _hasTime=YES;_lastTime=time;
    // No street lights through the tunnel roof. Its own four local sources
    // use their separate, bounded underground pool.
    if (strength<=.005f || [_city tunnelLightsNear:eye].length) {
        for (LCStreetLightSlot *slot in _slots) {
            slot.node.light.intensity=0;slot.node.hidden=YES;slot.emitter=nil;slot.blend=0;
        }
        _desired=@[];_active=NO;return;
    }
    // A cut/teleport well beyond the previous selection radius leaves all
    // prior pools invisible. Reuse those slots immediately rather than
    // waiting for an irrelevant fade at the distant old location.
    BOOL cut=_active && simd_distance_squared(_lastEye,eye)>100.f*100.f;
    if (cut) for (LCStreetLightSlot *slot in _slots) {
        slot.node.light.intensity=0;slot.node.hidden=YES;slot.emitter=nil;slot.blend=0;
    }
    BOOL initial=!_active||cut;_active=YES;
    if (initial || time-_lastSelect>.25f || simd_distance_squared(_lastEye,eye)>9.f) {
        _desired=[self nearEye:eye];_lastSelect=time;_lastEye=eye;
    }
    NSMutableSet<NSString *> *desired=[NSMutableSet set],*assigned=[NSMutableSet set];
    for (LCStreetEmitter *e in _desired) [desired addObject:e.identifier];
    for (LCStreetLightSlot *slot in _slots) {
        if (!slot.emitter) continue;
        BOOL retain=[desired containsObject:slot.emitter.identifier];
        slot.blend=simd_clamp(slot.blend+(retain?1:-1)*dt*4.f,0.f,1.f);
        if (!retain && slot.blend<=0) slot.emitter=nil;
        if (slot.emitter) [assigned addObject:slot.emitter.identifier];
    }
    for (LCStreetEmitter *e in _desired) {
        if ([assigned containsObject:e.identifier]) continue;
        LCStreetLightSlot *free=nil;
        for (LCStreetLightSlot *slot in _slots) if (!slot.emitter) { free=slot;break; }
        if (!free && _slots.count<LampBudget) free=[self newSlot];
        if (!free) continue;
        [self assign:e to:free initial:initial];[assigned addObject:e.identifier];
    }
    for (LCStreetLightSlot *slot in _slots) {
        float power=slot.emitter ? (slot.emitter.spot ? 820.f : 525.f)*slot.blend*strength : 0;
        slot.node.light.intensity=power;slot.node.hidden=power<.5f;
    }
}
@end
