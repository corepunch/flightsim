// Actual production renderer, stock station geometry/materials and a fixed
// valid fixture camera from each existing PropWitness room. Run the same
// source against the old/new engine; no private assets or owner save.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "World.h"
#import "TextureImages.h"
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <mach/mach.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); return 1; } } while (0)
@interface TextureTestWorld : DWorld @end
@implementation TextureTestWorld
- (NSURL *)saveURL { static NSURL *u; static dispatch_once_t once; dispatch_once(&once, ^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];}); return u; }
@end

static void Memory(NSString *station, NSString *phase, id<MTLDevice> device) {
    task_vm_info_data_t vm={0}; mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS)
        printf("MEM %s %s physical=%llu resident=%llu metal=%lu\n",station.UTF8String,phase.UTF8String,
               (unsigned long long)vm.phys_footprint,(unsigned long long)vm.resident_size,(unsigned long)device.currentAllocatedSize);
}
static NSString *RasterKindName(id contents) {
    switch (RenderTextureRasterRepresentation(contents)) {
        case RenderTextureRasterCGImage:return @"cg";
        case RenderTextureRasterMetal:return @"metal";
        case RenderTextureRasterPlatformImage:return @"platform";
        case RenderTextureRasterNone:return @"other";
    }
    return @"other";
}
static NSDictionary *MaterialRow(NSString *name, SCNMaterial *material) {
    SCNMaterialProperty *p=material.diffuse,*emit=material.emission;
    CGSize size=RenderTextureRasterPixelSize(p.contents),emissionSize=RenderTextureRasterPixelSize(emit.contents);
    return @{ @"shader":name, @"name":material.name?:@"", @"kind":RasterKindName(p.contents),
              @"width":@(size.width),@"height":@(size.height), @"wrapS":@(p.wrapS),@"wrapT":@(p.wrapT),@"mip":@(p.mipFilter),
              @"min":@(p.minificationFilter),@"mag":@(p.magnificationFilter),@"anisotropy":@(p.maxAnisotropy),
              @"intensity":@(p.intensity),@"mapping":@(p.mappingChannel),@"lightmapChannel":@(material.multiply.mappingChannel),
              @"lighting":material.lightingModelName?:@"",@"emission":@(emit.intensity),@"emissionKind":RasterKindName(emit.contents),
              @"emissionWidth":@(emissionSize.width),@"emissionHeight":@(emissionSize.height),
              @"emissionWrapS":@(emit.wrapS),@"emissionWrapT":@(emit.wrapT),@"emissionMip":@(emit.mipFilter),
              @"emissionMin":@(emit.minificationFilter),@"emissionMag":@(emit.magnificationFilter),@"emissionAnisotropy":@(emit.maxAnisotropy),
              @"emissionMapping":@(emit.mappingChannel),@"blend":@(material.blendMode),@"transparencyMode":@(material.transparencyMode),
              @"transparency":@(material.transparency),@"writesDepth":@(material.writesToDepthBuffer),@"readsDepth":@(material.readsFromDepthBuffer),
              @"doubleSided":@(material.doubleSided),@"shaderModifiers":material.shaderModifiers?:@{} };
}

static BOOL SaveFrame(SCNRenderer *renderer,NSURL *file) {
    CGSize size=CGSizeMake(800,450); [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:1 withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *rep=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return png.length>1024 && [png writeToURL:file atomically:YES];
}

int main(int argc,char **argv) { @autoreleasepool {
    __weak id previousTexture=nil, previousRenderer=nil;
    __weak SCNNode *previousRoot=nil;
    __weak SCNGeometry *previousGeometry=nil;
    __weak SCNMaterial *previousMaterial=nil;
    @autoreleasepool {
        CHECK(argc==2 || argc==3);
        BOOL capture=argc==2 || strcmp(argv[2],"--cpu-only")!=0;
        NSURL *out=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
        CHECK([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
        [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
        DWorld *w=[[TextureTestWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w);
        SCNScene *scene=[SCNScene scene];SCNNode *cam=SCNNode.node;cam.camera=SCNCamera.camera;[scene.rootNode addChildNode:cam];
        WorldScene *sw=[[WorldScene alloc]initWithParent:scene.rootNode];
        DRenderer *dr;
        // Do not keep constructor autoreleases alive for an entire multi-map
        // witness. Only the production scene/material owners survive this scope.
        @autoreleasepool { dr=[[DRenderer alloc]initWithWorld:w scene:scene camera:cam parent:scene.rootNode worldScene:sw device:device]; }
        SCNRenderer *renderer=capture?[SCNRenderer rendererWithDevice:device options:nil]:nil;
        renderer.scene=scene;renderer.pointOfView=cam;renderer.autoenablesDefaultLighting=NO;
        const struct { __unsafe_unretained NSString *station; simd_float3 eye,target; float pitch; } views[]={
            {@"drift",{-15,0,53.42f},{-22.74f,1.49f,51.62f},-.03f},
            {@"freeport",{3.7f,0,30.25f},{6.3f,1.15f,31.25f},-.12f},
            {@"helix",{-22,0,16.0f},{-24.55f,.9f,15.25f},-.15f},
        };
        CGSize viewport=CGSizeMake(800,450);
        Memory(@"all",@"initial",device);
        for (NSUInteger i=0;i<sizeof(views)/sizeof(*views);i++) {
            @autoreleasepool {
                NSString *station=views[i].station;
                if(i){NSMutableDictionary *state=[[w careerState] mutableCopy];[state removeObjectForKey:@"fleetWorld"];state[@"dock"]=station;state[@"lastDock"]=station;
                    CHECK([w loadCareer:state] && [w.interior isEqualToString:station]);}
                [dr sync:0 viewport:viewport];CHECK(sw.renderer && !dr.stationLoadError);
                // These are previously reached fixture floor points, not modified
                // geometry or an assertion of a new walk through gameplay.
                w.player.position=views[i].eye;simd_float3 d=views[i].target-views[i].eye;
                w.lookYaw=atan2f(d.x,d.z);w.lookPitch=views[i].pitch;
                for(int tick=0;tick<120;tick++){[w step:1.f/60 input:(DInput){0}];[dr sync:1.f/60 viewport:viewport];}
                [SCNTransaction flush];
                Memory(station,@"loaded",device);
                NSMutableArray *rows=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];__block NSUInteger images=0,logical=0,direct=0;
                __block __weak id uniqueDriftTexture=nil;
                __block __weak SCNMaterial *uniqueDriftMaterial=nil;
                WorldEnumerateStaticMaterials(sw.renderer,^(NSString *name,SCNMaterial *material){
                    NSDictionary *row=MaterialRow(name,material);[rows addObject:row];
                    id image=material.diffuse.contents;
                    if(image && [row[@"width"] unsignedIntegerValue] && ![seen containsObject:[NSValue valueWithNonretainedObject:image]]) {
                        [seen addObject:[NSValue valueWithNonretainedObject:image]];images++;
                        logical += [row[@"width"] unsignedIntegerValue]*[row[@"height"] unsignedIntegerValue]*4;
                        direct += [row[@"kind"] isEqualToString:@"cg"];
                    }
                    if(i==0 && [name isEqualToString:@"textures/drift-props/propheroreceivingdeskcontrols0"]) {
                        uniqueDriftTexture=image;uniqueDriftMaterial=material;
                    }
                });
                [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"shader"] compare:b[@"shader"]];}];
                CHECK(images>0 && rows.count>0);
                NSData *json=[NSJSONSerialization dataWithJSONObject:rows options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
                CHECK([json writeToURL:[out URLByAppendingPathComponent:[station stringByAppendingPathExtension:@"json"]] atomically:YES]);
                printf("TEXTURE %s materials=%lu unique=%lu direct=%lu logicalRGBA=%lu\n",station.UTF8String,(unsigned long)rows.count,(unsigned long)images,(unsigned long)direct,(unsigned long)logical);
                if(capture){CHECK(SaveFrame(renderer,[out URLByAppendingPathComponent:[station stringByAppendingPathExtension:@"png"]]));Memory(station,@"drawn",device);}
                if(i==0){
                    CHECK(uniqueDriftTexture && uniqueDriftMaterial);previousTexture=uniqueDriftTexture;
                    previousMaterial=uniqueDriftMaterial;previousRenderer=sw.renderer;previousRoot=sw.renderer.node;
                    __block __weak SCNGeometry *matched=nil;
                    [sw.renderer.node enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop){
                        if([node.geometry.materials containsObject:uniqueDriftMaterial]) {matched=node.geometry;*stop=YES;}
                    }];CHECK(matched);previousGeometry=matched;
                }
            }
            @autoreleasepool { [SCNTransaction flush]; }
            if(i>0) printf("RETIRED %s prior Drift-only receiver renderer=%d root=%d geometry=%d material=%d image=%d\n",views[i].station.UTF8String,
                         previousRenderer!=nil,previousRoot!=nil,previousGeometry!=nil,previousMaterial!=nil,previousTexture!=nil);
        }
        renderer.scene=nil;renderer.pointOfView=nil;renderer=nil;
        sw.renderer=nil;dr=nil;sw=nil;scene=nil;cam=nil;w=nil;
        [SCNTransaction flush];
    }
    @autoreleasepool { [SCNTransaction flush]; }
    printf("RELEASED all prior Drift-only receiver renderer=%d root=%d geometry=%d material=%d image=%d\n",
           previousRenderer!=nil,previousRoot!=nil,previousGeometry!=nil,previousMaterial!=nil,previousTexture!=nil);
    return 0;
} }
