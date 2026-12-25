#import "HInterior.h"
#import "HCharacterVisual.h"
#import "Shared.h"
#import "WorldLighting.h"
#import "WorldProbeMaterial.h"
#import "WorldDirectShadow.h"
#import "TextureImages.h"
#import <math.h>

@implementation HInteriorPortal
+ (instancetype)portalFromLayout:(NSDictionary *)layout {
    if (![layout[@"landmarks"] isKindOfClass:NSArray.class]) return nil;
    for (NSDictionary *row in layout[@"landmarks"]) {
        if (![row isKindOfClass:NSDictionary.class] || ![row[@"id"] isEqual:@"grand-meridian"]) continue;
        NSDictionary *entry=row[@"publicInterior"];
        if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"id"] isEqual:@"grand-meridian"]) return nil;
        HInteriorPortal *p=[self new];
        if (!HPoint(entry[@"door"],&p->_door) || !HPoint(entry[@"inward"],&p->_inward) || !HPoint(entry[@"stance"],&p->_stance) ||
            fabsf(simd_length(p.inward)-1)>.001f || simd_distance(p.stance,p.door-p.inward*.95f)>.002f) return nil;
        return p;
    }
    return nil;
}
- (BOOL)allowsEntry:(HWorld *)world {
    HPerson *player=world.player;
    // Strict base-floor contact, not a roof, vehicle, deck or nearby garage.
    if (player.activity!=HActivityOnFoot || world.photoMode || world.hasReachableMissionContact || player.jumpElapsed || player.swingAge || world.currentCar || world.carTransition ||
        simd_distance(player.position,_stance)>.85f || simd_dot(HForward(player.yaw),_inward)<.25f || ![world clear:player.position radius:.38f]) return NO;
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
    NSURL *directory=nil;
    for (NSURL *root in HDataDirectories()) {
        NSURL *candidate=[root URLByAppendingPathComponent:@"interiors/grand-meridian" isDirectory:YES];
        if ([NSFileManager.defaultManager fileExistsAtPath:[candidate URLByAppendingPathComponent:@"lobby.bsp"].path]) {directory=candidate;break;}
    }
    if (!directory) {HInvalid(error,@"Grand Meridian map not installed");return nil;}
    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
        interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1 error:error];
    _asset=[loader loadWorldAtURL:[directory URLByAppendingPathComponent:@"lobby.bsp"] unitsPerMeter:32 error:error];
    if (!_asset || !_asset.collision) return nil;
    NSArray *roles=@[@"pale-stone",@"ivory",@"dark-walnut",@"brass",@"marble",@"black-marble",@"red-carpet",@"velvet",@"glow",@"book",@"lobby-title"];
    NSArray *props=@[@"wood1",@"wood_dark",@"leather",@"cream",@"brass"];
    NSSet *sharedProps=[NSSet setWithArray:@[@"wood1",@"cream"]];
    NSMutableDictionary *materials=[NSMutableDictionary dictionary];
    __block BOOL missing=NO;
    _renderer=[_asset rendererWithMaterials:^SCNMaterial *(NSString *name, CGSize *size){
        if ([name hasPrefix:@"textures/"]) name=[name substringFromIndex:9];
        if ([name hasPrefix:@"depot/"]) return nil; // compiler sealing sky / clip, never draw
        BOOL bakedFurniture=[name hasPrefix:@"meridian-props/"];
        if (!bakedFurniture&&![name hasPrefix:@"meridian/"]) {missing=YES;return nil;}
        NSString *role=[name substringFromIndex:bakedFurniture?15:9];
        if (![(bakedFurniture?props:roles) containsObject:role]) {missing=YES;return nil;}
        SCNMaterial *m=materials[name];
        if (!m) {
            // Reuse the exact already-shipped City source URL for shared
            // finishes. Only the formerly editor-only two are in this room.
            NSURL *url=nil;
            if (bakedFurniture&&[sharedProps containsObject:role]) {
                NSString *path=[NSString stringWithFormat:@"street-props/%@.jpg",role];
                for (NSURL *root in HDataDirectories()) {
                    NSURL *candidate=[root URLByAppendingPathComponent:path];
                    if ([NSFileManager.defaultManager fileExistsAtPath:candidate.path]) {url=candidate;break;}
                }
            } else if (bakedFurniture&&[role isEqual:@"brass"]) {
                // The Q3 vertex shader and wall lightmap shader need separate
                // material roles, but share one exact authored source raster.
                url=[directory URLByAppendingPathComponent:@"textures/meridian/brass.jpg"];
            } else url=[directory URLByAppendingPathComponent:[NSString stringWithFormat:@"textures/%@.jpg",name]];
            // Source-sized renderer-owned raster. The weak shared provider does
            // not pin an abandoned room's textures or create NSImage wrappers.
            CGImageRef image=url?RenderCopyOpaqueJPEG(url):NULL;
            if (!image) {missing=YES;return nil;}
            m=[SCNMaterial material];m.name=name;m.lightingModelName=SCNLightingModelConstant;
            m.diffuse.contents=CFBridgingRelease(image);m.diffuse.wrapS=m.diffuse.wrapT=SCNWrapModeRepeat;
            m.diffuse.minificationFilter=m.diffuse.magnificationFilter=SCNFilterModeLinear;m.diffuse.mipFilter=SCNFilterModeLinear;
            if ([role isEqual:@"glow"]) m.emission.contents=m.diffuse.contents;
            materials[name]=m;
        }
        if (size)*size=RenderTextureRasterPixelSize(m.diffuse.contents);
        return m;
    } error:error];
    if (!_renderer || missing) {HInvalid(error,@"Grand Meridian BSP texture contract failed");return nil;}
    // Start just inside the sealed doors (map +Y inward is engine -Z).
    _position=SandboxStickToFloor(_asset.collision,(simd_float3){0,.08f,-1.15f},IndoorHull,.25f,.45f);
    WorldTrace start=[_asset.collision traceFrom:_position to:_position mins:IndoorHull.mins maxs:IndoorHull.maxs purpose:WorldTraceMovement];
    if (start.startSolid || !isfinite(_position.y) || _position.y>.10f || _position.y<-.01f) {HInvalid(error,@"Grand Meridian entry hull obstructed");return nil;}
    _actors=[SCNNode node];_actors.name=@"Harbor:interior:grand-meridian:actors";
    _actorRoot=[SCNNode node];_actorRoot.name=@"Harbor:interior:player";
    _visual=[characters characterWithIdentity:player.identifier appearance:player.appearance clothVariant:player.clothVariant];
    if (!_visual) return nil;
    [_actors addChildNode:_actorRoot];[_actorRoot addChildNode:_visual.node];
    if ([_visual respondsToSelector:@selector(materialInstances)]) _probeMaterials=_visual.materialInstances;
    if (_probeMaterials) for (SCNMaterial *m in _probeMaterials) WorldConfigureProbeMaterial(m);
    else _probeMaterials=WorldProbeMaterials(_visual.node);
    if (!_probeMaterials.count) {HInvalid(error,@"Grand Meridian player probe materials unavailable");return nil;}
    if ([_renderer conformsToProtocol:@protocol(WorldBakedDirectLightingV1)])
        _directShadow=[[WorldDirectShadow alloc]initWithRenderer:(id<WorldRenderer,WorldBakedDirectLightingV1>)_renderer parent:_actors];
    BOOL hasDirect=[NSFileManager.defaultManager fileExistsAtPath:[directory URLByAppendingPathComponent:@"lobby.direct.json"].path];
    if (hasDirect&&!_directShadow) {HInvalid(error,@"Grand Meridian's optional cooked fixture channel is invalid");return nil;}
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
