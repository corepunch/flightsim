// Native Metal proof that the Kestrel provider is inherited by Driftline and
// celestial directions survive changing from sector to a local scene frame.
#import "Render.h"
#import "Shared.h"
#import <Cocoa/Cocoa.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);} } while(0)

static NSBitmapImageRep *Frame(SCNRenderer *r,SCNNode *cam) {
    r.pointOfView=cam;[SCNTransaction flush];
    NSImage *img=[r snapshotAtTime:0 withSize:NSMakeSize(384,256) antialiasingMode:SCNAntialiasingModeNone];
    CHECK(img && img.TIFFRepresentation.length);
    return [NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];
}
static double Difference(NSBitmapImageRep *a,NSBitmapImageRep *b,NSUInteger *different) {
    CHECK(a.pixelsWide==b.pixelsWide&&a.pixelsHigh==b.pixelsHigh);
    double sum=0;NSUInteger n=0;
    for(NSInteger y=0;y<a.pixelsHigh;y++)for(NSInteger x=0;x<a.pixelsWide;x++){
        NSColor *pa=[[a colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        NSColor *pb=[[b colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        CHECK(pa&&pb);
        double d=(fabs(pa.redComponent-pb.redComponent)+fabs(pa.greenComponent-pb.greenComponent)+fabs(pa.blueComponent-pb.blueComponent))/3;
        sum+=d;n+=d>.025;
    }
    if(different)*different=n;
    return sum/(a.pixelsWide*a.pixelsHigh);
}
int main(void){@autoreleasepool{
    [NSApplication sharedApplication];setvbuf(stdout,NULL,_IONBF,0);
    EngineRegisterPackages(EngineRegistry.shared);
    FSSetGame(@"KestrelFrontier");NSError *error=nil;
    id<FlightSpaceV1> kestrel=FlightSpaceForCurrentGame(&error);CHECK(kestrel&&!error);
    FSSetGame(@"Driftline");id<FlightSpaceV1> drift=FlightSpaceForCurrentGame(&error);
    CHECK(drift==kestrel&&!error);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
    id<FlightSkyRenderer> sky=[drift makeSkyWithDevice:device seed:FlightSpaceDefaultSkySeed hdr:NO];
    CHECK(sky&&sky.node.geometry&&sky.node.categoryBitMask==RenderCategoryBackground&&!sky.node.castsShadow);
    CHECK(sky.node.childNodes.count==1&&sky.node.childNodes.firstObject.geometry.geometryElements.firstObject.primitiveCount==150000);
    SCNScene *scene=SCNScene.scene;[scene.rootNode addChildNode:sky.node];
    SCNNode *cam=SCNNode.node;cam.camera=SCNCamera.camera;cam.camera.fieldOfView=70;
    cam.camera.zNear=.1;cam.camera.zFar=125;[scene.rootNode addChildNode:cam];
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];CHECK(r);r.scene=scene;
    r.autoenablesDefaultLighting=NO;
    // View of the real ringed globe; existing default sector sky.
    [cam simdLookAt:simd_make_float3(-.51,.075,-.86)];simd_quatf sectorLook=cam.simdOrientation;
    NSBitmapImageRep *reference=Frame(r,cam);
    NSUInteger changed=0;NSBitmapImageRep *turn=nil;
    sky.node.simdPosition=cam.simdPosition=(simd_float3){205,-52,347};
    NSBitmapImageRep *translated=Frame(r,cam);double move=Difference(reference,translated,&changed);
    printf("infinite sky world translation mean RGB %.8f (%lu changed pixels)\n",move,(unsigned long)changed);CHECK(move<.001);
    // A real rotated local space sees the same sky along the same physical
    // sector direction, even though its local camera heading differs.
    simd_quatf q=simd_quaternion(1.570796327f,(simd_float3){0,1,0});
    sky.node.simdOrientation=q;cam.simdOrientation=simd_mul(q,sectorLook);
    NSBitmapImageRep *local=Frame(r,cam);double parity=Difference(reference,local,&changed);
    printf("sector/local sky parity mean RGB %.8f (%lu changed pixels)\n",parity,(unsigned long)changed);CHECK(parity<.005);
    // Keep local camera fixed, but rotate the sky: this must genuinely move
    // the globe/starfield; otherwise the parity test could pass a dead shader.
    sky.node.simdOrientation=simd_quaternion(0,(simd_float3){0,1,0});turn=Frame(r,cam);
    double rotated=Difference(local,turn,&changed);printf("sky changes on physical turn %.5f (%lu changed pixels)\n",rotated,(unsigned long)changed);CHECK(rotated>.03&&changed>1000);
    // Opaque foreground remains opaque even though the sky is infinite and
    // contains additive point sprites. An open neighboring ray still sees it.
    sky.node.simdOrientation=q;
    SCNNode *wall=[SCNNode nodeWithGeometry:[SCNPlane planeWithWidth:1 height:2]];
    wall.geometry.firstMaterial.diffuse.contents=NSColor.blackColor;
    wall.geometry.firstMaterial.lightingModelName=SCNLightingModelConstant;
    wall.geometry.firstMaterial.doubleSided=YES;
    wall.simdPosition=cam.simdPosition+simd_act(cam.simdOrientation,(simd_float3){0,0,-1});
    wall.simdOrientation=cam.simdOrientation;[scene.rootNode addChildNode:wall];
    NSBitmapImageRep *masked=Frame(r,cam);
    NSUInteger blocked=0;for(NSInteger y=64;y<192;y++)for(NSInteger x=168;x<216;x++){
        NSColor *pixel=[[masked colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        blocked+=pixel.redComponent<.005&&pixel.greenComponent<.005&&pixel.blueComponent<.005;
    }
    printf("opaque foreground pixels %lu/6144; background shares Kestrel renderer\n",(unsigned long)blocked);CHECK(blocked==6144);
    return 0;
}}
