#import "HInterior.h"
#import "HCharacterVisual.h"
#import "Shared.h"
#import "WorldLighting.h"
#import "WorldProbeMaterial.h"
#import "WorldDirectShadow.h"
#import "TextureImages.h"
#import <math.h>

// Asset manifests are not filesystem authority. Restrict resource keys to safe
// components and keep every approved runtime raster under a known data root.
static BOOL InteriorSlug(id value) {
    if (![value isKindOfClass:NSString.class] || ![value length] || [value length]>64) return NO;
    static NSCharacterSet *invalid;static dispatch_once_t once;
    dispatch_once(&once,^{invalid=[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789_-"] invertedSet];});
    return [(NSString *)value rangeOfCharacterFromSet:invalid].location==NSNotFound;
}
static BOOL InteriorRole(id value) {
    if (![value isKindOfClass:NSString.class])return NO;
    NSArray *c=[value componentsSeparatedByString:@"/"];return c.count==2&&InteriorSlug(c[0])&&InteriorSlug(c[1]);
}
@implementation HInteriorPortal
+ (NSArray<HInteriorPortal *> *)portalsFromLayout:(NSDictionary *)layout {
    if (![layout[@"landmarks"] isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *out=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
    for (NSDictionary *row in layout[@"landmarks"]) {
        if (![row isKindOfClass:NSDictionary.class])continue;
        NSDictionary *entry=row[@"publicInterior"];if (!entry) continue;
        NSString *identifier=row[@"id"],*name=row[@"name"];
        if (![entry isKindOfClass:NSDictionary.class] || !InteriorSlug(identifier) || ![entry[@"id"] isEqual:identifier] ||
            ![name isKindOfClass:NSString.class] || !name.length || [seen containsObject:identifier]) return @[];
        HInteriorPortal *p=[self new];p->_identifier=[identifier copy];p->_name=[name copy];
        if (!HPoint(entry[@"door"],&p->_door) || !HPoint(entry[@"inward"],&p->_inward) || !HPoint(entry[@"stance"],&p->_stance) ||
            fabsf(simd_length(p.inward)-1)>.001f || simd_distance(p.stance,p.door-p.inward*.95f)>.002f) return @[];
        [out addObject:p];[seen addObject:identifier];
    }
    return [out copy];
}
- (BOOL)allowsEntry:(HWorld *)world {
    HPerson *player=world.player;
    // Strict base-floor contact, not a roof, vehicle, deck or nearby garage.
    if (player.activity!=HActivityOnFoot || simd_distance(player.position,_stance)>.85f ||
        simd_dot(HForward(player.yaw),_inward)<.25f || world.photoMode || world.hasReachableMissionContact ||
        player.jumpElapsed || player.swingAge || world.currentCar || world.carTransition || ![world clear:player.position radius:.38f]) return NO;
    NSNumber *floor=[world.city groundSurfaceAt:player.position];
    return floor && fabsf(world.playerBase-floor.floatValue)<.25f;
}
@end

static const SandboxHull IndoorHull={{-.38f,0,-.38f},{.38f,1.77f,.38f},.25f};
@implementation HInterior {
    id<WorldAssetV1> _asset;
    id<HCharacterVisual> _visual;
    HPerson *_pose;
    SCNNode *_actorRoot;
    NSArray<SCNMaterial *> *_probeMaterials;
    float _probeStamp[10];bool _probeValid;
    WorldDirectShadow *_directShadow;
    float _lookYaw,_pitch,_walkSpeed,_travelSincePublish;
}
- (instancetype)initWithPortal:(HInteriorPortal *)portal player:(HPerson *)player
                    characters:(HCharacterVisualLibrary *)characters error:(NSError **)error {
    if (!(self=[super init])) return nil;
    if (!portal || !characters) return nil;
    NSURL *directory=nil;NSDictionary *manifest=nil;
    for (NSURL *root in HDataDirectories()) {
        NSURL *candidate=[[root URLByAppendingPathComponent:@"interiors" isDirectory:YES] URLByAppendingPathComponent:portal.identifier isDirectory:YES];
        NSData *bytes=[NSData dataWithContentsOfURL:[candidate URLByAppendingPathComponent:@"materials.json"]];
        if (!bytes) continue;
        id json=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL];
        if ([json isKindOfClass:NSDictionary.class]) {manifest=json;directory=candidate;}break;
    }
    NSString *map=manifest[@"map"];NSDictionary *roles=manifest[@"materials"];NSArray *emissive=manifest[@"emissive"];
    if (!directory||!InteriorSlug(map)||![roles isKindOfClass:NSDictionary.class]||!roles.count||
        ![emissive isKindOfClass:NSArray.class]) {HInvalid(error,@"Public interior material manifest unavailable");return nil;}
    for(NSString *role in roles) if (!InteriorRole(role)||!InteriorRole(roles[role])) {HInvalid(error,@"Invalid interior material reference");return nil;}
    for(NSString *role in emissive) if (![roles objectForKey:role]) {HInvalid(error,@"Invalid emissive role");return nil;}
    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
        interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1 error:error];
    _asset=[loader loadWorldAtURL:[directory URLByAppendingPathComponent:[map stringByAppendingPathExtension:@"bsp"]] unitsPerMeter:32 error:error];
    if (!_asset || !_asset.collision) return nil;
    NSMutableDictionary *materials=[NSMutableDictionary dictionary];
    __block BOOL missing=NO;
    _renderer=[_asset rendererWithMaterials:^SCNMaterial *(NSString *name, CGSize *size){
        if ([name hasPrefix:@"textures/"]) name=[name substringFromIndex:9];
        if ([name hasPrefix:@"depot/"]) return nil; // compiler-only sky / clip
        NSString *source=roles[name];if(!source) {missing=YES;return nil;}
        SCNMaterial *m=materials[name];
        if (!m) {
            NSString *file=[source stringByAppendingPathExtension:@"jpg"];NSURL *url=nil;
            if([source hasPrefix:@"street-props/"]) {
                for (NSURL *root in HDataDirectories()) {
                    NSURL *candidate=[root URLByAppendingPathComponent:file];
                    if ([NSFileManager.defaultManager fileExistsAtPath:candidate.path]) {url=candidate;break;}
                }
            } else url=[[directory URLByAppendingPathComponent:@"textures"] URLByAppendingPathComponent:file];
            // Source-sized renderer-owned raster. The weak shared provider does
            // not pin an abandoned room's textures or create NSImage wrappers.
            CGImageRef image=url?RenderCopyOpaqueJPEG(url):NULL;
            if (!image) {missing=YES;return nil;}
            m=[SCNMaterial material];m.name=name;m.lightingModelName=SCNLightingModelConstant;
            m.diffuse.contents=CFBridgingRelease(image);m.diffuse.wrapS=m.diffuse.wrapT=SCNWrapModeRepeat;
            m.diffuse.minificationFilter=m.diffuse.magnificationFilter=SCNFilterModeLinear;m.diffuse.mipFilter=SCNFilterModeLinear;
            if ([emissive containsObject:name]) m.emission.contents=m.diffuse.contents;
            materials[name]=m;
        }
        if (size)*size=RenderTextureRasterPixelSize(m.diffuse.contents);
        return m;
    } error:error];
    if (!_renderer || missing) {HInvalid(error,@"Public interior BSP texture contract failed");return nil;}
    // The exit uses the real threshold. An authored landing may put a third-
    // person entrant farther inside a deep vestibule, not alter the camera.
    const simd_float2 threshold={0,-1.15f};
    simd_float2 landing=threshold;
    if (manifest[@"entryLanding"]) {
        if (!HPoint(manifest[@"entryLanding"],&landing)||simd_distance(landing,threshold)>4.f) {
            HInvalid(error,@"Invalid public interior entry landing");return nil;
        }
        simd_float3 from={threshold.x,.08f,threshold.y},to={landing.x,.08f,landing.y};
        WorldTrace approach=[_asset.collision traceFrom:from to:to mins:IndoorHull.mins maxs:IndoorHull.maxs purpose:WorldTraceMovement];
        if (approach.startSolid || approach.fraction<1.f) {HInvalid(error,@"Blocked public interior entry landing");return nil;}
    }
    _position=SandboxStickToFloor(_asset.collision,(simd_float3){landing.x,.08f,landing.y},IndoorHull,.25f,.45f);
    WorldTrace start=[_asset.collision traceFrom:_position to:_position mins:IndoorHull.mins maxs:IndoorHull.maxs purpose:WorldTraceMovement];
    if (start.startSolid || !isfinite(_position.y) || _position.y>.10f || _position.y<-.01f) {HInvalid(error,@"Public interior entry hull obstructed");return nil;}
    _actors=[SCNNode node];_actors.name=[NSString stringWithFormat:@"Harbor:interior:%@:actors",portal.identifier];
    _actorRoot=[SCNNode node];_actorRoot.name=@"Harbor:interior:player";
    _visual=[characters characterWithIdentity:player.identifier appearance:player.appearance clothVariant:player.clothVariant];
    if (!_visual) return nil;
    [_actors addChildNode:_actorRoot];[_actorRoot addChildNode:_visual.node];
    if ([_visual respondsToSelector:@selector(materialInstances)]) _probeMaterials=_visual.materialInstances;
    if (_probeMaterials) for (SCNMaterial *m in _probeMaterials) WorldConfigureProbeMaterial(m);
    else _probeMaterials=WorldProbeMaterials(_visual.node);
    if (!_probeMaterials.count) {HInvalid(error,@"Public interior player probe materials unavailable");return nil;}
    if ([_renderer conformsToProtocol:@protocol(WorldBakedDirectLightingV1)])
        _directShadow=[[WorldDirectShadow alloc]initWithRenderer:(id<WorldRenderer,WorldBakedDirectLightingV1>)_renderer parent:_actors];
    BOOL hasDirect=[NSFileManager.defaultManager fileExistsAtPath:[directory URLByAppendingPathComponent:[map stringByAppendingString:@".direct.json"]].path];
    if (hasDirect&&!_directShadow) {HInvalid(error,@"Invalid optional interior fixture channel");return nil;}
    _pose=[[HPerson alloc]initWithID:player.identifier position:(simd_float2){0,-1.15f} yaw:0 appearance:player.appearance];
    _pose.activity=HActivityOnFoot;_pose.gait=HGaitIdle;
    [_visual setVisible:YES];
    [self publishToCamera:nil dt:0];
    return self;
}
- (BOOL)nearExit {return simd_distance(_position.xz,(simd_float2){0,-1.15f})<.86f;}
- (NSDictionary *)animationReceipt {
    NSMutableDictionary *receipt=[[_visual animationReceipt] mutableCopy];
    receipt[@"localDirectShadowAvailable"]=@(_directShadow!=nil);
    receipt[@"localDirectShadowActive"]=@(_directShadow.active);return receipt;
}
- (BOOL)tick:(HarborInput)input dt:(float)dt {
    if (input.interact && self.nearExit && simd_dot(HForward(_pose.yaw),(simd_float2){0,1})>.25f) return YES;
    simd_float2 delta=input.look*(simd_float2){2.4f,1.6f}*dt+input.lookDelta;
    if (isfinite(delta.x)) _lookYaw=HShortAngle(_lookYaw+delta.x);
    if (isfinite(delta.y)) _pitch=HClamp(_pitch+delta.y,-.75f,.32f);
    simd_float2 forward=HForward(_lookYaw),right={-forward.y,forward.x},move=forward*input.move.y+right*input.move.x;
    float yaw=_pose.yaw;HPlayerWalkIntent(move,6.5f,dt,&yaw,&_walkSpeed);_pose.yaw=yaw; // same continuous Harbor turn/acceleration
    simd_float3 start=_position;simd_float2 f=HForward(_pose.yaw);
    _position=SandboxSlideMove(_asset.collision,start,start+(simd_float3){f.x,0,f.y}*_walkSpeed*dt,IndoorHull);
    _position=SandboxStickToFloor(_asset.collision,_position,IndoorHull,.25f,.5f);
    float travel=simd_distance(start.xz,_position.xz);_travelSincePublish+=travel;_pose.speed=dt>0?travel/dt:0;
    _yaw=_pose.yaw;
    return NO;
}
- (void)publishToCamera:(SCNNode *)camera dt:(float)dt {
    _actorRoot.simdPosition=_position;_actorRoot.simdEulerAngles=(simd_float3){0,-_pose.yaw,0};
    HCharacterAction action=HCharacterActionForActor(_pose);
    if(dt>0)action.speed=_travelSincePublish/dt;_travelSincePublish=0;
    [_visual playAction:action identity:_pose.identifier player:YES deltaTime:dt];
    WorldLightSample sample={.ambient={.025f,.025f,.025f},.direction={0,1,0}};
    if ([_asset conformsToProtocol:@protocol(WorldIlluminationV1)]) {
        WorldLightSample baked;
        if ([(id<WorldIlluminationV1>)_asset sampleLightAt:_position+(simd_float3){0,1.35f,0} result:&baked]) sample=baked;
    }
    WorldPaintProbeMaterials(_probeMaterials,sample,_probeStamp,&_probeValid);
    [_directShadow updateCasters:@[_actorRoot]];
    if (!camera)return;
    simd_float2 f=HForward(_lookYaw);simd_float3 forward={f.x,0,f.y};
    simd_float3 focus=_position+(simd_float3){0,1.35f,0};
    simd_float3 desired=focus-forward*3.1f+(simd_float3){-f.y,.58f+_pitch*.95f,f.x}*.72f;
    simd_float3 eye=SandboxPullCamera(_asset.collision,focus,desired,.18f);
    camera.camera.zNear=.065;camera.camera.zFar=65;camera.camera.fieldOfView=57;
    camera.simdPosition=eye;[camera simdLookAt:focus+forward*.42f up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
}
@end
