// QA ONLY: native on-foot map render after actual walking. The public checkout
// does not carry the separate owner-authorized crew runtime; render the real
// BSP node alone, never substitute capsules/placeholder props or imply a HUD
// screenshot. Identical fixed native cameras for original and candidate map.
#import "World.h"
#import "Shared.h"
#import <Metal/Metal.h>

static NSString *MessArtifacts(void) {
    return NSProcessInfo.processInfo.environment[@"FREEPORT_MESS_NATIVE_ARTIFACTS"];
}
static void MessSnapshot(DWorld *w, id<MTLDevice> gpu, NSString *tag,
                              simd_float3 goal, simd_float3 target) {
    CHECK([w.interior isEqual:@"freeport"] && w.activity==DOnFoot);
    CHECK([[w zoneName] isEqual:@"driftline.zone.mess"]);
    CHECK(hypotf(w.player.position.x-goal.x,w.player.position.z-goal.z)<.15f);
    CHECK(fabsf(w.player.position.y-goal.y)<.22f);
    CHECK(FSURL(@"industrial-surfaces",@"materials",@"json"));
    const CGSize size={1280,720};
    SCNScene *scene=[SCNScene scene];
    SCNNode *root=[SCNNode node],*productionCamera=[SCNNode node];
    productionCamera.camera=[SCNCamera camera];
    [scene.rootNode addChildNode:root];[scene.rootNode addChildNode:productionCamera];
    WorldScene *sw=[[WorldScene alloc]initWithParent:root];
    DRenderer *r=[[DRenderer alloc]initWithWorld:w scene:scene camera:productionCamera parent:root worldScene:sw];
    [r sync:1.f/60 viewport:size];CHECK(sw.renderer && sw.renderer.node);
    SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];
    camera.camera.zNear=.06;camera.camera.zFar=400;camera.camera.fieldOfView=58;
    camera.simdPosition=goal+(simd_float3){0,1.80f,0};
    camera.simdOrientation=LookRotation(target-camera.simdPosition,(simd_float3){0,1,0});
    [scene.rootNode addChildNode:camera];
    // Same production world/PVS/lightmap/material implementation, but an
    // independent fixed review camera within the reached player hull.
    [sw bakeWithQueue:[gpu newCommandQueue]];
    [sw updateForCamera:camera viewport:size time:0];
    SCNNode *world=[sw.renderer.node clone];
    __block NSUInteger mapped=0,emitters=0;
    [world enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
        for (SCNMaterial *m in n.geometry.materials) {
            if ([m.diffuse.contents isKindOfClass:NSImage.class] && m.multiply.contents) ++mapped;
            if ([m.emission.contents isKindOfClass:NSImage.class]) ++emitters;
        }
    }];
    CHECK(mapped>0 && emitters>0);
    SCNScene *room=[SCNScene scene];room.background.contents=NSColor.blackColor;
    [room.rootNode addChildNode:world];
    SCNNode *fixed=[camera clone];[room.rootNode addChildNode:fixed];
    SCNRenderer *offscreen=[SCNRenderer rendererWithDevice:gpu options:nil];
    offscreen.scene=room;offscreen.pointOfView=fixed;offscreen.autoenablesDefaultLighting=NO;
    [SCNTransaction flush];
    NSImage *img=[offscreen snapshotAtTime:0 withSize:NSMakeSize(size.width,size.height)
                         antialiasingMode:SCNAntialiasingModeMultisampling4X];
    NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];
    CHECK(bmp.pixelsWide==1280 && bmp.pixelsHigh==720);
    NSData *png=[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CHECK(png.length>12000);
    NSString *dir=MessArtifacts();
    CHECK([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *path=[dir stringByAppendingPathComponent:[tag stringByAppendingPathExtension:@"png"]];
    CHECK([png writeToFile:path atomically:YES]);
    printf("PASS native Metal actual BSP %s: %lu mapped batches, %lu emissive batches; fixed camera (%.2f %.2f %.2f) after physical arrival\n",
        tag.UTF8String,(unsigned long)mapped,(unsigned long)emitters,goal.x,goal.y+1.80f,goal.z);
}
// Enter here after the stock public Freeport walk actually reached mess-floor.
// This extra route is mandatory even if the CI Metal device is unavailable.
static void CaptureMessWalk(DWorld *w) {
    id<MTLDevice> gpu=MessArtifacts().length?MTLCreateSystemDefaultDevice():nil;
    if(MessArtifacts().length&&!gpu) puts("SKIP native mess images: no Metal device; physical route still mandatory.");
    if(gpu) MessSnapshot(w,gpu,@"dining",(simd_float3){-3.55,0,30.6},(simd_float3){-6.4,1.35,32.8});
    const simd_float3 arrival[]={{-3.55,0,26.5},{3.65,0,26.6}};
    Walk(w,arrival,sizeof(arrival)/sizeof(*arrival));
    if(gpu) MessSnapshot(w,gpu,@"arrival",arrival[1],(simd_float3){1.6,1.4,33.2});
    const simd_float3 galley[]={{2.8,0,29.3}};
    Walk(w,galley,sizeof(galley)/sizeof(*galley));
    if(gpu) MessSnapshot(w,gpu,@"galley",galley[0],(simd_float3){6.6,1.35,31.2});
    const simd_float3 trayReturn[]={{4,0,32},{2.45,0,34.2}};
    Walk(w,trayReturn,sizeof(trayReturn)/sizeof(*trayReturn));
    if(gpu) MessSnapshot(w,gpu,@"return",trayReturn[1],(simd_float3){-.2,1.08,35.35});
    const simd_float3 back[]={{4,0,32},{3.6,0,26.5},{-3.55,0,26.5},{-3.55,0,30.6}};
    Walk(w,back,sizeof(back)/sizeof(*back));
    puts("PASS real Freeport mess route: dining, galley, tray return and steward aisle, returned to original mess post.");
}
