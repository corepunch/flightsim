// Exercise actual first-frame lighting transitions; never use the player's save.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "World.h"
#import "TextureImages.h"
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); exit(1); } } while (0)
@interface LightingTestWorld : DWorld @end
@implementation LightingTestWorld
- (NSURL *)saveURL {
    static NSURL *u; static dispatch_once_t once;
    dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});
    return u;
}
@end

static BOOL Visible(SCNNode *node) {
    for (;node;node=node.parentNode) if (node.hidden || node.opacity<=0) return NO;
    return YES;
}
// Optional authoring receipt from the installed production BSP renderer. No
// resources are regenerated or injected by this observation.
static void CountInstalledCurves(WorldScene *scene,NSString *station) {
    NSString *root=NSProcessInfo.processInfo.environment[@"DRIFT_PATCH_GRID_RECEIPTS"];
    if(!root.length)return;
    __block uint64_t triangles=0,nodes=0;
    [scene.renderer.node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if(!n.geometry)return;nodes++;
        for(SCNGeometryElement *e in n.geometry.geometryElements){CHECK(e.primitiveType==SCNGeometryPrimitiveTypeTriangles);triangles+=e.primitiveCount;}
    }];
    CHECK(nodes&&triangles);
    NSData *d=[NSJSONSerialization dataWithJSONObject:@{@"triangles":@(triangles),@"drawNodes":@(nodes)} options:0 error:NULL];
    CHECK([d writeToFile:[root stringByAppendingPathComponent:[station stringByAppendingPathExtension:@"json"]] atomically:YES]);
}
static void CheckScene(SCNNode *root, WorldScene *sw, BOOL expectBSP, BOOL drift, BOOL onFoot) {
    __block NSUInteger fixtures=0,groups=0,localSpot=0,suns=0,materialBatches=0;
    [root enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop) {
        if ([n.name isEqual:@"DriftHangarPracticalLights"]) {
            ++groups; CHECK(n.childNodes.count==4 && Visible(n)==drift);
            for (SCNNode *f in n.childNodes) {
                CHECK([f.light.type isEqual:SCNLightTypeOmni] && f.light.attenuationEndDistance>0);
                if (Visible(f)) ++fixtures;
            }
        }
        SCNLight *l=n.light;
        if (!l || !Visible(n)) return;
        if ([l.type isEqual:SCNLightTypeDirectional]) {
            ++suns; CHECK(expectBSP ? l.intensity<300 : l.intensity>500);
        }
        if ([l.type isEqual:SCNLightTypeSpot] || [l.type isEqual:SCNLightTypeOmni]) {
            CHECK(l.attenuationEndDistance>0);
            if ([l.type isEqual:SCNLightTypeSpot]) {
                ++localSpot; CHECK(l.intensity>0 && (!expectBSP || l.intensity<100));
            }
        }
    }];
    CHECK(groups==1 && fixtures==(drift?4:0) && localSpot==(onFoot?1:0) && suns==1);
    CHECK((sw.renderer!=nil)==expectBSP);
    [sw.renderer.node enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
        for (SCNMaterial *m in node.geometry.materials) if (m.multiply.contents) {
            CHECK([m.lightingModelName isEqual:SCNLightingModelConstant] && m.multiply.mappingChannel==1);
            ++materialBatches;
        }
    }];
    CHECK(!expectBSP || materialBatches>0);
}
// Compare one actual fixture's shipping shader in a deterministic Metal scene.
// Only baked irradiance varies. A dark room must not turn off a powered lens.
static void CheckSelfIllumination(WorldScene *sw) {
    __block SCNMaterial *fixture=nil;
    [sw.renderer.node enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
        for (SCNMaterial *m in n.geometry.materials) {
            if (RenderTextureRasterRepresentation(m.emission.contents)==RenderTextureRasterNone) continue;
            CGSize raster=RenderTextureRasterPixelSize(m.emission.contents);CHECK(raster.width>0&&raster.height>0);
            fixture=[m copy]; *stop=YES; break;
        }
    }];
    CHECK(fixture && fixture.shaderModifiers[SCNShaderModifierEntryPointSurface]);
    fixture.doubleSided=YES; fixture.diffuse.contents=NSColor.blackColor;
    fixture.emission.contents=[NSColor colorWithSRGBRed:.7 green:.5 blue:.17 alpha:1];
    fixture.emission.intensity=1;
    SCNNode *tile=[SCNNode nodeWithGeometry:[SCNPlane planeWithWidth:1 height:1]];
    tile.geometry.materials=@[fixture];
    SCNScene *scene=[SCNScene scene]; [scene.rootNode addChildNode:tile];
    SCNNode *cam=[SCNNode node]; cam.camera=[SCNCamera camera];
    cam.camera.usesOrthographicProjection=YES; cam.camera.orthographicScale=.62; cam.position=SCNVector3Make(0,0,2);
    [scene.rootNode addChildNode:cam];
    id<MTLDevice> gpu=MTLCreateSystemDefaultDevice(); CHECK(gpu);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:gpu options:nil]; r.scene=scene; r.pointOfView=cam; r.autoenablesDefaultLighting=NO;
    NSColor *results[2];
    for(int pass=0;pass<2;pass++){
        fixture.multiply.contents=pass?NSColor.whiteColor:NSColor.blackColor;
        [SCNTransaction flush];
        NSImage *img=[r snapshotAtTime:1.0 withSize:NSMakeSize(32,32) antialiasingMode:SCNAntialiasingModeNone];
        NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];
        results[pass]=[[bmp colorAtX:16 y:16] colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; CHECK(results[pass]);
    }
    CHECK(results[0].redComponent>.3 && results[0].greenComponent>.15);
    CHECK(fabs(results[0].redComponent-results[1].redComponent)<.01 &&
          fabs(results[0].greenComponent-results[1].greenComponent)<.01 &&
          fabs(results[0].blueComponent-results[1].blueComponent)<.01);
    puts("PASS native Metal: powered fixture stays luminous and matches under black/white baked irradiance.");
}
#include "ParkingTransitWitness.h"
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication]; FSSetGame(@"Driftline"); EngineRegisterPackages(EngineRegistry.shared);
    DTrade *trade=[DTrade loadDefault:NULL]; CHECK(trade);
    DWorld *w=[[LightingTestWorld alloc] initWithTrade:trade];
    SCNScene *scene=[SCNScene scene]; SCNNode *cam=[SCNNode node]; cam.camera=[SCNCamera camera];
    SCNNode *root=scene.rootNode; [root addChildNode:cam];
    WorldScene *sw=[[WorldScene alloc] initWithParent:root];
    DRenderer *r=[[DRenderer alloc] initWithWorld:w scene:scene camera:cam parent:root worldScene:sw device:nil];
    CGSize view=CGSizeMake(1280,720);
    [r sync:0 viewport:view]; CheckScene(root,sw,YES,YES,YES); CountInstalledCurves(sw,@"drift"); CheckSelfIllumination(sw);
    DCraft *ship=[w craftNamed:w.trade.ledger.ship]; CHECK(ship);
    w.player.position=ship.position+(simd_float3){0,0,4}; [w step:1.f/60 input:(DInput){.confirm=true}];
    CHECK(w.aboard && [w.interior isEqual:@"ship"]);
    [r sync:0 viewport:view]; CheckScene(root,sw,YES,NO,YES);
    w.player.position=(simd_float3){0,.75f,26.4f}; [w step:1.f/60 input:(DInput){.confirm=true}]; CHECK(w.activity==DFlying);ParkingTransit(w);
    ship.position=(simd_float3){-500,300,-600}; [r sync:0 viewport:view]; CheckScene(root,sw,NO,NO,NO);
    NSMutableDictionary *st=[[w careerState] mutableCopy];[st removeObjectForKey:@"fleetWorld"]; st[@"dock"]=@"helix"; st[@"lastDock"]=@"helix";
    CHECK([w loadCareer:st] && [w.interior isEqual:@"helix"]);
    [r sync:0 viewport:view]; CheckScene(root,sw,YES,NO,YES); CountInstalledCurves(sw,@"helix");
    puts("PASS native lighting: 4 distinct frames (Drift -> cabin -> open space -> Helix), bounded lights, HUD-independent BSP lightmaps.");
    return 0;
} }
