// QA ONLY: native on-foot map render after actual walking. The public checkout
// does not carry the separate owner-authorized crew runtime; render the real
// BSP node alone, never substitute capsules/placeholder props or imply a HUD
// screenshot. Identical fixed native cameras for original and candidate map.
#import "World.h"
#import "Shared.h"
#import <Metal/Metal.h>

static NSString *ReceivingArtifacts(void) {
    return NSProcessInfo.processInfo.environment[@"DRIFTLINE_RECEIVING_ARTIFACTS"];
}
static void ReceivingSnapshot(DWorld *w, id<MTLDevice> gpu, NSString *tag,
                              simd_float3 goal, simd_float3 target) {
    CHECK([w.interior isEqual:@"drift"] && w.activity==DOnFoot);
    CHECK([[w zoneName] isEqual:@"driftline.zone.cargo"]);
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
    NSString *dir=ReceivingArtifacts();
    CHECK([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *path=[dir stringByAppendingPathComponent:[tag stringByAppendingPathExtension:@"png"]];
    CHECK([png writeToFile:path atomically:YES]);
    printf("PASS native Metal actual BSP %s: %lu mapped batches, %lu emissive batches; fixed camera (%.2f %.2f %.2f) after physical arrival\n",
        tag.UTF8String,(unsigned long)mapped,(unsigned long)emitters,goal.x,goal.y+1.80f,goal.z);
}
static void CaptureReceivingWalk(DWorld *w) {
    if (!ReceivingArtifacts().length) return;
    id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();
    if (!gpu) {
        puts("SKIP native receiving images: no Metal device on this hosted runner; actual normal-input FootWitness remains mandatory.");
        return;
    }
    const simd_float3 arrival[]={{0,0,54},{-6.55,0,54},{-6.55,0,56.05}};
    Walk(w,arrival,sizeof(arrival)/sizeof(*arrival));
    ReceivingSnapshot(w,gpu,@"arrival",arrival[2],(simd_float3){-17.9,1.9,51.5});
    const simd_float3 inspect[]={{-12.5,0,56.05},{-14.65,0,56.9}};
    Walk(w,inspect,sizeof(inspect)/sizeof(*inspect));
    ReceivingSnapshot(w,gpu,@"inspection",inspect[1],(simd_float3){-14.1,2.1,51.5});
    const simd_float3 hoist[]={{-20,0,56.9},{-24.8,0,57.2}};
    Walk(w,hoist,sizeof(hoist)/sizeof(*hoist));
    ReceivingSnapshot(w,gpu,@"hoist",hoist[1],(simd_float3){-18.75,2.35,51.45});
    const simd_float3 back[]={{-23,0,54.8},{-12.5,0,54.8},{-12.5,0,54},{0,0,54},{0,0,45}};
    Walk(w,back,sizeof(back)/sizeof(*back));
}
