#import "WorldDirectShadow.h"
#import <math.h>

enum { DirectShadowCategory = 1 << 12 };

// Reconstruct just the stored direct component through SceneKit's *standard*
// Lambert forward equation and true GPU shadow map. Cancel its incident
// cosine because it was already included in the offline irradiance. The
// remainder of the baked diffuse is emitted unchanged as a self-lit term.
static NSString *const DirectSurface =
    @"#pragma arguments\n"
     "texture2d<float> fixtureDirect;\n"
     "float3 fixturePosition;\n"
     "#pragma body\n"
     "constexpr sampler bakedSampler(filter::linear, address::clamp_to_edge);\n"
     "float3 total = _surface.multiply.rgb;\n"
     "float3 direct = clamp(fixtureDirect.sample(bakedSampler, _surface.multiplyTexcoord).rgb, 0.0, total);\n"
     "float3 base = _surface.diffuse.rgb;\n"
     "float3 light = (scn_frame.viewTransform * float4(fixturePosition, 1.0)).xyz;\n"
     "float cosine = max(0.001, dot(normalize(_surface.normal), normalize(light - _surface.position)));\n"
     "_surface.emission.rgb += base * (total - direct);\n"
     "_surface.diffuse.rgb = base * direct / cosine;\n"
     "_surface.multiply.rgb = 1.0;\n"
     "_surface.ambient.rgb = 0.0;\n";

static BOOL Visible(SCNNode *node) {
    for (;node;node=node.parentNode) if (node.hidden || node.opacity<=0) return NO;
    return YES;
}

@protocol WorldCGColor <NSObject>
- (CGColorRef)CGColor;
@end

static id GrayColor(BOOL white) {
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGFloat v=white?1:0,rgba[4]={v,v,v,1};
    CGColorRef color=CGColorCreate(space,rgba);
    CGColorSpaceRelease(space);
    return CFBridgingRelease(color);
}

static BOOL NoEmission(SCNMaterial *material) {
    id contents=material.emission.contents;
    if (!contents || !material.emission.intensity) return YES;
    if (![contents respondsToSelector:@selector(CGColor)]) return NO;
    CGColorRef color=[(id<WorldCGColor>)contents CGColor];
    if (!color) return NO;
    const CGFloat *components=CGColorGetComponents(color);
    size_t n=CGColorGetNumberOfComponents(color);
    if (!components || n<2) return NO;
    for (size_t i=0;i+1<n;i++) if (fabs(components[i])>1.e-6) return NO;
    return YES;
}

@interface WorldDirectReceiver : NSObject
@property(nonatomic,strong) SCNNode *node;
@property(nonatomic,strong) SCNMaterial *baked, *split;
@property(nonatomic) NSUInteger category;
@end
@implementation WorldDirectReceiver @end

@implementation WorldDirectShadow {
    SCNNode *_parent, *_world, *_lamp;
    NSArray<WorldDirectReceiver *> *_receivers;
    NSMapTable<SCNNode *,NSNumber *> *_actorMasks, *_lightMasks;
    WorldDirectFixture _source;
    BOOL _active, _hasFixturePosition;
    NSUInteger _ordinaryLightMask;
    simd_float3 _lastFixturePosition;
}

- (instancetype)initWithRenderer:(id<WorldRenderer, WorldBakedDirectLightingV1>)renderer parent:(SCNNode *)parent {
    if (!(self=[super init])) return nil;
    if (!parent || !renderer.node || ![renderer directFixture:&_source]) return nil;
    _parent=parent;
    _world=renderer.node;
    NSMutableArray *receivers=[NSMutableArray array];
    for (SCNNode *node in renderer.directReceivers) {
        SCNMaterial *baked=node.geometry.firstMaterial;
        SCNMaterialProperty *direct=[renderer directIrradianceForReceiver:node];
        // The birth of another lighting path must never silently discard a
        // shader, material tint, real emissive texture or non-opaque surface.
        // Version 1 intentionally supports straightforward matte receivers.
        if (!direct || node.geometry.materials.count!=1 ||
            ![baked.lightingModelName isEqual:SCNLightingModelConstant] ||
            !baked.multiply.contents || baked.multiply.mappingChannel!=1 ||
            (node.categoryBitMask&DirectShadowCategory) || baked.shaderModifiers.count || baked.transparency<1 ||
            !baked.readsFromDepthBuffer || !baked.writesToDepthBuffer ||
            !NoEmission(baked)) return nil;
        SCNMaterial *split=[baked copy];
        split.lightingModelName=SCNLightingModelLambert;
        split.emission.contents=GrayColor(NO);
        split.emission.intensity=1;
        split.ambient.contents=GrayColor(NO);
        split.specular.contents=GrayColor(NO);
        // The old baked matte surface did not use a normal map for direct
        // lighting. Keep the actual geometric incidence for its reconstruction.
        split.normal.contents=nil;
        split.shaderModifiers=@{SCNShaderModifierEntryPointSurface:DirectSurface};
        [split setValue:direct forKey:@"fixtureDirect"];
        WorldDirectReceiver *row=[WorldDirectReceiver new];
        row.node=node; row.baked=baked; row.split=split; row.category=node.categoryBitMask;
        [receivers addObject:row];
    }
    if (!receivers.count) return nil;
    _receivers=receivers.copy;
    _actorMasks=[NSMapTable weakToStrongObjectsMapTable];
    _lightMasks=[NSMapTable weakToStrongObjectsMapTable];
    _lamp=[SCNNode node];
    _lamp.name=@"BakedDirectFixtureShadow";
    _lamp.simdPosition=_source.origin;
    simd_float3 direction=simd_normalize(_source.target-_source.origin);
    simd_float3 up=fabsf(direction.y)>.95f?(simd_float3){0,0,1}:(simd_float3){0,1,0};
    [_lamp lookAt:SCNVector3Make(_source.target.x,_source.target.y,_source.target.z)
        up:SCNVector3Make(up.x,up.y,up.z) localFront:SCNVector3Make(0,0,-1)];
    SCNLight *light=_lamp.light=[SCNLight light];
    _ordinaryLightMask=light.categoryBitMask;
    light.type=SCNLightTypeSpot;
    light.intensity=1000;
    light.color=GrayColor(YES);
    light.categoryBitMask=DirectShadowCategory;
    light.shadowMode=SCNShadowModeForward;
    light.shadowRadius=1;
    light.shadowSampleCount=4;
    light.shadowColor=GrayColor(NO);
    light.shadowMapSize=CGSizeMake(1024,1024);
    light.zNear=.05;
    light.zFar=_source.rangeMetres+.5f;
    // The true direct texture already contains the author's exact angular and
    // distance attenuation. A fully lit camera includes its bilinear fringe;
    // no light is added beyond the nonzero recorded contribution.
    light.spotInnerAngle=MIN(175.f,_source.coneDegrees+6);
    light.spotOuterAngle=MIN(177.f,_source.coneDegrees+8);
    light.attenuationStartDistance=_source.rangeMetres+1;
    light.attenuationEndDistance=_source.rangeMetres+2;
    return self;
}

// The same mesh's conservative world-local bounding sphere decides whether
// it could intersect the finite light frustum. No identity or gait estimate.
- (BOOL)couldCast:(SCNNode *)actor {
    if (!Visible(actor)) return NO;
    SCNVector3 lo,hi;
    if (![actor getBoundingBoxMin:&lo max:&hi]) return YES;
    simd_float3 boundsMin={FLT_MAX,FLT_MAX,FLT_MAX},boundsMax={-FLT_MAX,-FLT_MAX,-FLT_MAX};
    for (unsigned i=0;i<8;i++) {
        simd_float3 p={i&1?hi.x:lo.x,i&2?hi.y:lo.y,i&4?hi.z:lo.z};
        p=[_world simdConvertPosition:p fromNode:actor];
        boundsMin=simd_min(boundsMin,p);
        boundsMax=simd_max(boundsMax,p);
    }
    simd_float3 c=(boundsMin+boundsMax)*.5f-_source.origin;
    float r=simd_length(boundsMax-boundsMin)*.5f;
    if (!isfinite(r)) return YES;
    simd_float3 axis=simd_normalize(_source.target-_source.origin);
    float along=simd_dot(c,axis);
    float lateral=simd_length(c-along*axis);
    float tangent=tanf((float)_lamp.light.spotOuterAngle*(float)M_PI/360.f);
    return along+r>=0 && along-r<=_source.rangeMetres+.5f &&
           lateral<=fmaxf(0,along+r)*tangent+r;
}

- (BOOL)isActive { return _active; }

- (void)activate {
    if (_active) return;
    [_world addChildNode:_lamp];
    _lamp.light.castsShadow=YES;
    for (WorldDirectReceiver *row in _receivers) {
        row.node.geometry.firstMaterial=row.split;
        row.node.categoryBitMask=DirectShadowCategory;
    }
    _active=YES;
}

- (void)updateCasters:(NSArray<SCNNode *> *)actors {
    NSMutableArray *near=[NSMutableArray array];
    for (SCNNode *actor in actors) if ([self couldCast:actor]) [near addObject:actor];
    if (!near.count) { [self invalidate]; return; }

    // Only the two certified, independently shaded Constant character
    // providers may share this receiver's light category. Future PBR actors
    // must not acquire an unintended direct light merely to cast a shadow.
    NSHashTable *live=[NSHashTable weakObjectsHashTable];
    __block BOOL supported=YES;
    for (SCNNode *actor in near)
        [actor enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
            if (!node.geometry || !node.castsShadow || !Visible(node)) return;
            if (!node.geometry.materials.count) { supported=NO; *stop=YES; return; }
            for (SCNMaterial *material in node.geometry.materials)
                if (![material.lightingModelName isEqual:SCNLightingModelConstant]) {
                    supported=NO; *stop=YES; return;
                }
            [live addObject:node];
        }];
    if (!supported || !live.count) { [self invalidate]; return; }

    NSMutableSet *receiverNodes=[NSMutableSet set];
    for (WorldDirectReceiver *row in _receivers) {
        if (row.node.geometry.firstMaterial!=(_active?row.split:row.baked) ||
            row.node.categoryBitMask!=(_active?DirectShadowCategory:row.category)) {
            [self invalidate];
            return;
        }
        [receiverNodes addObject:row.node];
    }
    NSMutableArray *ordinaryLights=[NSMutableArray array];
    // Reserve bit 12 only for this feature. A foreign geometry bit or
    // explicit light-category owner disables the entire optional fixture,
    // rather than illuminating another object or stealing its light.
    [_parent enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
        if (node.geometry && (node.categoryBitMask&DirectShadowCategory) &&
            ![receiverNodes containsObject:node] && ![_actorMasks objectForKey:node]) {
            supported=NO; *stop=YES; return;
        }
        if (node==_lamp || !node.light || !(node.light.categoryBitMask&DirectShadowCategory)) return;
        if (node.light.categoryBitMask!=_ordinaryLightMask) {
            supported=NO; *stop=YES; return;
        }
        [ordinaryLights addObject:node];
    }];
    if (!supported) { [self invalidate]; return; }

    [self activate];
    for (SCNNode *node in live) {
        if (![_actorMasks objectForKey:node]) [_actorMasks setObject:@(node.categoryBitMask) forKey:node];
        node.categoryBitMask|=DirectShadowCategory;
    }
    for (SCNNode *node in _actorMasks.keyEnumerator.allObjects) if (![live containsObject:node]) {
        node.categoryBitMask=(node.categoryBitMask&~DirectShadowCategory)|
                             ([[_actorMasks objectForKey:node] unsignedIntegerValue]&DirectShadowCategory);
        [_actorMasks removeObjectForKey:node];
    }
    // Ordinary default all-category lights remain available everywhere else.
    for (SCNNode *node in ordinaryLights) {
        if (![_lightMasks objectForKey:node]) [_lightMasks setObject:@(node.light.categoryBitMask) forKey:node];
        node.light.categoryBitMask&=~DirectShadowCategory;
    }
    simd_float3 origin=_lamp.simdWorldPosition;
    if (!_hasFixturePosition || simd_length_squared(origin-_lastFixturePosition)>1.e-10f) {
        NSValue *value=[NSValue valueWithSCNVector3:SCNVector3Make(origin.x,origin.y,origin.z)];
        for (WorldDirectReceiver *row in _receivers) [row.split setValue:value forKey:@"fixturePosition"];
        _lastFixturePosition=origin;
        _hasFixturePosition=YES;
    }
}

- (void)invalidate {
    if (!_active) return;
    for (WorldDirectReceiver *row in _receivers) {
        if (row.node.geometry.firstMaterial==row.split) row.node.geometry.firstMaterial=row.baked;
        if (row.node.categoryBitMask==DirectShadowCategory) row.node.categoryBitMask=row.category;
    }
    for (SCNNode *node in _actorMasks) node.categoryBitMask=(node.categoryBitMask&~DirectShadowCategory)|
        ([[_actorMasks objectForKey:node] unsignedIntegerValue]&DirectShadowCategory);
    for (SCNNode *node in _lightMasks) node.light.categoryBitMask=(node.light.categoryBitMask&~DirectShadowCategory)|
        ([[_lightMasks objectForKey:node] unsignedIntegerValue]&DirectShadowCategory);
    [_actorMasks removeAllObjects];
    [_lightMasks removeAllObjects];
    [_lamp removeFromParentNode];
    _active=NO;
}
- (void)dealloc { [self invalidate]; }
@end
