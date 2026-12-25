#import "../cgame/Driftline.h"
#import "Shared.h"
#import "World.h"
#import "WorldDirectShadow.h"
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); exit(1); } }while(0)
#import "StationWalkWitness.h"
static CGSize ViewSize(void){return CGSizeMake(960,720);}
static NSBitmapImageRep *Frame(SCNRenderer *renderer) {
    [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:0 withSize:ViewSize() antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    CHECK(bmp && bmp.pixelsWide==960 && bmp.pixelsHigh==720);
    return bmp;
}
static void Save(NSBitmapImageRep *bmp,NSString *path){
    if(path) CHECK([[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:path atomically:YES]);
}
static NSUInteger Diff(NSBitmapImageRep *a,NSBitmapImageRep *b,int threshold,int *peak){
    CHECK(a.pixelsWide==b.pixelsWide&&a.pixelsHigh==b.pixelsHigh&&a.bitsPerSample==8&&b.bitsPerSample==8);
    CHECK(a.samplesPerPixel>=3&&b.samplesPerPixel>=3);
    NSUInteger count=0;int maximum=0;
    for(NSInteger y=0;y<a.pixelsHigh;y++)for(NSInteger x=0;x<a.pixelsWide;x++){
        const uint8_t *p=a.bitmapData+y*a.bytesPerRow+x*a.samplesPerPixel,*q=b.bitmapData+y*b.bytesPerRow+x*b.samplesPerPixel;
        int d=0;for(int k=0;k<3;k++)d=MAX(d,abs(p[k]-q[k]));
        if(d>threshold)count++;maximum=MAX(maximum,d);
    }
    *peak=maximum;return count;
}
static SCNNode *Lamp(SCNNode *world){return [world childNodeWithName:@"BakedDirectFixtureShadow" recursively:YES];}

static void Capture(SCNRenderer *renderer,DRenderer *view,DWorld *world,WorldScene *sw,NSString *dir,NSString *name,BOOL shouldCast){
    WorldDirectShadow *shadow=[view valueForKey:@"directShadow"];
    CHECK(shadow);
    NSDictionary *cast=[view valueForKey:@"people"];SCNNode *player=cast[world.player.identifier];CHECK(player);
    NSDictionary *poseBefore=[DPeople animationReceipt:player];
    if([name hasPrefix:@"walking"])CHECK([poseBefore[@"semantic"]isEqual:@"walk"]||[poseBefore[@"semantic"]isEqual:@"run"]);
    NSString *(^path)(NSString *)=^NSString *(NSString *s){return dir?[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.png",name,s]]:nil;};
    // The production helper controls its material and caster categories.
    [shadow invalidate];NSBitmapImageRep *baseline=Frame(renderer);Save(baseline,path(@"baseline"));
    [shadow updateCasters:cast.allValues];
    SCNNode *lamp=Lamp(sw.renderer.node);CHECK((lamp!=nil)==shadow.isActive);
    if(shouldCast)CHECK(lamp&&shadow.isActive);
    if(lamp)lamp.light.castsShadow=NO;
    NSBitmapImageRep *unoccluded=Frame(renderer);Save(unoccluded,path(@"split-no-cast"));
    if(lamp)lamp.light.castsShadow=YES;
    NSBitmapImageRep *occluded=Frame(renderer);Save(occluded,path(@"split-cast"));
    int peak0=0,peak1=0;NSUInteger baseDiff=Diff(baseline,unoccluded,3,&peak0),castDiff=Diff(unoccluded,occluded,3,&peak1);
    CHECK(baseDiff==0 && peak0<=3);
    if(shouldCast)CHECK(castDiff>200&&peak1>12);
    else CHECK(castDiff==0);
    if(lamp){
        NSMutableArray *parts=[NSMutableArray array];
        for(SCNNode *person in cast.allValues)
            [person enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
                if(n.geometry&&n.castsShadow){[parts addObject:n];n.castsShadow=NO;}
            }];
        NSBitmapImageRep *noCaster=Frame(renderer);Save(noCaster,path(@"no-caster"));
        int peak;CHECK(Diff(unoccluded,noCaster,3,&peak)==0&&peak<=3);
        for(SCNNode*n in parts)n.castsShadow=YES;
        id<WorldBakedDirectLightingV1>direct=(id)sw.renderer;
        NSArray<SCNNode *> *receivers=direct.directReceivers;
        NSMutableArray *materials=[NSMutableArray array];
        for(SCNNode*n in receivers){
            [materials addObject:n.geometry.firstMaterial];
            SCNMaterial*m=[SCNMaterial material];m.lightingModelName=SCNLightingModelConstant;
            m.diffuse.contents=[NSColor colorWithSRGBRed:1 green:0 blue:1 alpha:1];
            n.geometry.firstMaterial=m;
        }
        NSBitmapImageRep *mask=Frame(renderer);Save(mask,path(@"receiver-mask"));
        for(NSUInteger i=0;i<materials.count;i++)receivers[i].geometry.firstMaterial=materials[i];
        // Nonreceiver pixels, including actual emissive lamps and actors, are
        // exactly unchanged by the direct split or its true projected shadow.
        for(NSInteger y=0;y<mask.pixelsHigh;y++)for(NSInteger x=0;x<mask.pixelsWide;x++){
            const uint8_t *m=mask.bitmapData+y*mask.bytesPerRow+x*mask.samplesPerPixel;
            if(m[0]>245&&m[1]<10&&m[2]>245)continue;
            const uint8_t *a=baseline.bitmapData+y*baseline.bytesPerRow+x*baseline.samplesPerPixel;
            const uint8_t *b=unoccluded.bitmapData+y*unoccluded.bytesPerRow+x*unoccluded.samplesPerPixel;
            const uint8_t *c=occluded.bitmapData+y*occluded.bytesPerRow+x*occluded.samplesPerPixel;
            CHECK(a[0]==b[0]&&a[1]==b[1]&&a[2]==b[2]&&b[0]==c[0]&&b[1]==c[1]&&b[2]==c[2]);
        }
        NSBitmapImageRep *restored=Frame(renderer);
        CHECK(Diff(occluded,restored,3,&peak)==0&&peak<=3);
    }
    // Verify the actual same physical actor did not change animation or world.
    CHECK([poseBefore isEqual:[DPeople animationReceipt:player]]&&cast[world.player.identifier]==player);
    printf("%s actual %.3f %.3f %.3f semantic=%s active=%d baseline RGB peak=%d shadow pixels>3=%lu peak=%d\n",
           name.UTF8String,world.player.position.x,world.player.position.y,world.player.position.z,
           [poseBefore[@"semantic"]UTF8String],shadow.isActive,peak0,(unsigned long)castDiff,peak1);
    fflush(stdout);
}
static void RejectForeignCategory(DRenderer *view,DWorld *world,WorldScene *sw,SCNNode *parent){
    WorldDirectShadow *shadow=[view valueForKey:@"directShadow"];CHECK(shadow&&shadow.isActive);
    NSDictionary *cast=[view valueForKey:@"people"];
    SCNNode *player=cast[world.player.identifier];
    __block SCNNode *part=nil;
    [player enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
        if(n.geometry&&n.castsShadow){part=n;*stop=YES;}
    }];
    CHECK(part && part.geometry.materials.count);
    NSArray *original=part.geometry.materials;
    NSMutableArray *modified=original.mutableCopy;
    SCNMaterial *pbr=[modified[0]copy];
    pbr.lightingModelName=SCNLightingModelPhysicallyBased;
    modified[0]=pbr;part.geometry.materials=modified;
    [shadow updateCasters:cast.allValues];
    CHECK(!shadow.isActive&&!Lamp(sw.renderer.node)&&part.geometry.firstMaterial==pbr);
    part.geometry.materials=original;
    [shadow updateCasters:cast.allValues];CHECK(shadow.isActive);

    SCNNode *foreign=[SCNNode nodeWithGeometry:[SCNSphere sphereWithRadius:.1]];
    foreign.categoryBitMask=1<<12;foreign.hidden=YES;
    [parent addChildNode:foreign];[shadow updateCasters:cast.allValues];
    CHECK(!shadow.isActive&&!Lamp(sw.renderer.node)&&foreign.categoryBitMask==(1<<12));
    [foreign removeFromParentNode];[shadow updateCasters:cast.allValues];CHECK(shadow.isActive);

    SCNNode *foreignLight=[SCNNode node];foreignLight.light=[SCNLight light];
    foreignLight.light.type=SCNLightTypeOmni;foreignLight.light.categoryBitMask=1<<12;
    [parent addChildNode:foreignLight];[shadow updateCasters:cast.allValues];
    CHECK(!shadow.isActive&&!Lamp(sw.renderer.node)&&foreignLight.light.categoryBitMask==(1<<12));
    [foreignLight removeFromParentNode];[shadow updateCasters:cast.allValues];CHECK(shadow.isActive);
    puts("PASS unsupported PBR caster or foreign geometry/light category disables fixture without changing original ownership.");
}
static double Median(NSArray<NSNumber *> *values) {
    NSArray *sorted=[values sortedArrayUsingSelector:@selector(compare:)];
    return [sorted[sorted.count/2] doubleValue];
}
static id<MTLTexture> ReviewTarget(id<MTLDevice> device,MTLPixelFormat format) {
    CGSize size=ViewSize();
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
        width:size.width height:size.height mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModePrivate;
    return [device newTextureWithDescriptor:d];
}
static void Bench(SCNRenderer *r,DRenderer *view) {
    WorldDirectShadow *shadow=[view valueForKey:@"directShadow"];CHECK(shadow);
    NSArray *actors=[[view valueForKey:@"people"]allValues];
    NSMutableArray *cpu[2]={[NSMutableArray array],[NSMutableArray array]};
    NSMutableArray *gpu[2]={[NSMutableArray array],[NSMutableArray array]};
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=ReviewTarget(r.device,MTLPixelFormatBGRA8Unorm_sRGB);
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLTexture> depth=ReviewTarget(r.device,MTLPixelFormatDepth32Float_Stencil8);
    CHECK(depth&&pass.colorAttachments[0].texture);
    pass.depthAttachment.texture=pass.stencilAttachment.texture=depth;
    pass.depthAttachment.loadAction=pass.stencilAttachment.loadAction=MTLLoadActionClear;
    pass.depthAttachment.clearDepth=r.usesReverseZ?0:1;
    double updateStart=CACurrentMediaTime();
    for(int i=0;i<120;i++) [shadow updateCasters:actors];
    double updateMS=(CACurrentMediaTime()-updateStart)*1000/120;
    const int order[]={0,1,1,0};
    for(int i=0;i<4;i++){
        int enabled=order[i];
        if(enabled){[shadow updateCasters:actors];CHECK(shadow.isActive);}else[shadow invalidate];
        [SCNTransaction flush];
        for(int frame=0;frame<16;frame++){@autoreleasepool{
            id<MTLCommandBuffer> cb=[r.commandQueue commandBuffer];
            double t=CACurrentMediaTime();
            [r renderAtTime:0 viewport:(CGRect){CGPointZero,ViewSize()} commandBuffer:cb passDescriptor:pass];
            double ms=(CACurrentMediaTime()-t)*1000;
            [cb commit];[cb waitUntilCompleted];
            CHECK(cb.status==MTLCommandBufferStatusCompleted);
            if(frame>=4){
                [cpu[enabled]addObject:@(ms)];
                CHECK(cb.GPUStartTime>0 && cb.GPUEndTime>cb.GPUStartTime);
                [gpu[enabled]addObject:@(1000*(cb.GPUEndTime-cb.GPUStartTime))];
            }
        }}
    }
    printf("ACTUAL matched native ABBA %lu+%lu warmed samples at 960x720, CPU encode med %.3f -> %.3fms, GPU command med %.3f -> %.3fms, active caster update %.4fms\n",
           (unsigned long)cpu[0].count,(unsigned long)cpu[1].count,Median(cpu[0]),Median(cpu[1]),Median(gpu[0]),Median(gpu[1]),updateMS);
    [shadow updateCasters:actors];
}
static void RejectStaleMap(void){
    // Normal public loader validates an exact paired sidecar; no map mutation.
    id<WorldLoaderV1>loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world") interface:@protocol(WorldLoaderV1) version:1 error:NULL];
    CHECK(loader);
    NSURL *old=FSURL(@"maps",@"drift",@"bsp");CHECK(old);
    NSURL *scratch=[[NSURL fileURLWithPath:NSTemporaryDirectory()]URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:scratch withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSURL *bsp=[scratch URLByAppendingPathComponent:@"stale.bsp"],*side=[scratch URLByAppendingPathComponent:@"stale.direct.json"];
    CHECK([NSFileManager.defaultManager copyItemAtURL:old toURL:bsp error:NULL]);
    CHECK([NSFileManager.defaultManager copyItemAtURL:FSURL(@"maps",@"freeport.direct",@"json") toURL:side error:NULL]);
    id<WorldAssetV1>asset=[loader loadWorldAtURL:bsp unitsPerMeter:32 error:NULL];CHECK(asset);
    id<WorldRenderer>render=[asset rendererWithMaterials:^SCNMaterial *(NSString *name,CGSize *size){return [SCNMaterial material];}error:NULL];CHECK(render);
    WorldDirectFixture fixture;
    CHECK([render conformsToProtocol:@protocol(WorldBakedDirectLightingV1)]&& ![(id<WorldBakedDirectLightingV1>)render directFixture:&fixture]);
    // Also reject malformed same-map data, even when the exact hash matches.
    CHECK([NSFileManager.defaultManager removeItemAtURL:bsp error:NULL]);
    CHECK([NSFileManager.defaultManager copyItemAtURL:FSURL(@"maps",@"freeport",@"bsp") toURL:bsp error:NULL]);
    NSData *canonical=[NSData dataWithContentsOfURL:FSURL(@"maps",@"freeport.direct",@"json")];
    CHECK([canonical writeToURL:side atomically:YES]);
    for(int test=0;test<5;test++){
        NSMutableDictionary *doc=[NSJSONSerialization JSONObjectWithData:canonical options:NSJSONReadingMutableContainers error:NULL];
        NSMutableArray *rows=doc[@"lightmaps"][0][@"texels"];
        if(test==1)[rows addObject:rows.firstObject]; // duplicate contribution
        if(test==2)[(NSMutableArray *)rows[0] replaceObjectAtIndex:0 withObject:@128]; // outside raw lightmap tile
        if(test==3)[(NSMutableArray *)rows[0] replaceObjectAtIndex:2 withObject:@255]; // exceeds actual base RGB
        if(test==4)doc[@"faces"]=@[@0]; // not physical receiving original chart
        NSData *modified=[NSJSONSerialization dataWithJSONObject:doc options:0 error:NULL];
        CHECK([modified writeToURL:side atomically:YES]);
        id<WorldAssetV1> map=[loader loadWorldAtURL:bsp unitsPerMeter:32 error:NULL]; CHECK(map);
        id<WorldRenderer> r=[map rendererWithMaterials:^SCNMaterial *(NSString *name,CGSize *size){return [SCNMaterial material];}error:NULL];CHECK(r);
        BOOL enabled=[(id<WorldBakedDirectLightingV1>)r directFixture:&fixture];
        CHECK(enabled==(test==0));
    }
    CHECK([NSFileManager.defaultManager removeItemAtURL:scratch error:NULL]);
    puts("PASS actual good sidecar and 5 invalid/stale map and chart cases; original baked scene preserved.");
}
int main(int argc,char **argv){@autoreleasepool{
    NSString *argument=argc==2?@(argv[1]):nil;CHECK(argc<=2);
    BOOL dataOnly=[argument isEqual:@"--data-only"];
    BOOL timing=[argument isEqual:@"--timing"];
    NSString *dir=(dataOnly||timing)?nil:argument;
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    RejectStaleMap();
    if(dataOnly)return 0;
    DTrade *trade=[DTrade loadDefault:NULL];DPeople *characters=[DPeople new];CHECK(trade&&[characters runtimeReady]);
    NSURL *store=[[NSURL fileURLWithPath:NSTemporaryDirectory()]URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    DWorld *world=[[DWorld alloc]initWithTrade:trade saveDirectory:store];CHECK(world);
    NSMutableDictionary *state=[world.careerState mutableCopy];[state removeObjectForKey:@"fleetWorld"];state[@"lastDock"]=@"freeport";state[@"dock"]=@"freeport";CHECK([world loadCareer:state]);
    SCNScene *scene=[SCNScene scene];SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];[scene.rootNode addChildNode:camera];
    WorldScene *sw=[[WorldScene alloc]initWithParent:scene.rootNode];DRenderer *view=[[DRenderer alloc]initWithWorld:world scene:scene camera:camera parent:scene.rootNode worldScene:sw device:nil characters:characters];CHECK(view&&!view.stationLoadError);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];CHECK(r.device);r.scene=scene;r.pointOfView=camera;r.autoenablesDefaultLighting=NO;
    void (^step)(DInput)=^(DInput input){[world step:1.f/60 input:input];[view sync:1.f/60 viewport:ViewSize()];CHECK(world.activity==DOnFoot&&!view.stationLoadError);};
    for(int t=0;t<45;t++)step((DInput){0});
    const simd_float3 mid[]={{0,0,4}};WalkWithStep(world,mid,1,^(DInput i,size_t n){step(i);});
    Capture(r,view,world,sw,dir,@"walking-under-spot",YES);
    for(int t=0;t<45;t++)step((DInput){0});
    Capture(r,view,world,sw,dir,@"under-spot",YES);
    RejectForeignCategory(view,world,sw,scene.rootNode);
    if(timing)Bench(r,view);
    const simd_float3 far[]={{0,0,8}};WalkWithStep(world,far,1,^(DInput i,size_t n){step(i);});for(int t=0;t<45;t++)step((DInput){0});
    Capture(r,view,world,sw,dir,@"beyond-cone",NO);
    SCNNode *player=[view valueForKey:@"people"][world.player.identifier];
    const simd_float3 exitGoals[]={{0,0,0},{0,0,-5.7}};
    WalkWithStep(world,exitGoals,2,^(DInput i,size_t n){step(i);});
    step((DInput){.confirm=true});
    CHECK(world.aboard&&[world.interior isEqual:@"ship"]&&
          [view valueForKey:@"people"][world.player.identifier]==player);
    CHECK(![scene.rootNode childNodeWithName:@"BakedDirectFixtureShadow" recursively:YES]);
    CHECK(![view valueForKey:@"directShadow"]);
    puts("PASS actual native authored direct fixture only shadows its own contribution; real airlock clears fixture without swapping the player.");
    return 0;
}}
