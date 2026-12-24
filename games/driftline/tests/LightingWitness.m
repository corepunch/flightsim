// Exercise actual first-frame lighting transitions; never use the player's save.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "Render.h"
#import "WorldLighting.h"
#import "../cgame/DHullGridLight.h"
#import "World.h"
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
            if (![m.emission.contents isKindOfClass:NSImage.class]) continue;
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

// The actual native DRenderer uses the exact v46 grid in station-local
// metres for imported movable ships. Cross-check displayed geometry colours
// against the independently loaded world facade, including OBJ nose rotation.
static simd_float3 Source3(SCNGeometrySource *s,NSUInteger i) {
    float q[3];memcpy(q,(const uint8_t *)s.data.bytes+s.dataOffset+i*s.dataStride,sizeof(q));return (simd_float3){q[0],q[1],q[2]};
}
static simd_float4 SourceColour(SCNGeometrySource *s,NSUInteger i) {
    simd_float4 c={1,1,1,1};if(!s)return c;
    const uint8_t *q=(const uint8_t *)s.data.bytes+s.dataOffset+i*s.dataStride;
    for(NSUInteger j=0;j<MIN(4,s.componentsPerVector);j++){if(s.floatComponents){float f;memcpy(&f,q+j*4,4);c[j]=f;}else c[j]=q[j]/255.f;}
    return c;
}
static void CheckHullEmit(SCNMaterial *material) {
    // Use the actual Glow material, not a mock replacement shader. Compare the
    // same powered surface with black and white vertex irradiance in Metal.
    SCNMaterial *glow=[material copy];glow.diffuse.contents=NSColor.blackColor;glow.doubleSided=YES;
    SCNScene *scene=[SCNScene scene];SCNNode *tile=[SCNNode node],*cam=[SCNNode node];[scene.rootNode addChildNode:tile];[scene.rootNode addChildNode:cam];
    cam.camera=[SCNCamera camera];cam.camera.usesOrthographicProjection=YES;cam.camera.orthographicScale=.62;cam.position=SCNVector3Make(0,0,2);
    id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();CHECK(gpu);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:gpu options:nil];r.scene=scene;r.pointOfView=cam;r.autoenablesDefaultLighting=NO;
    SCNGeometry *plane=[SCNPlane planeWithWidth:1 height:1];NSUInteger count=[plane geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount;
    NSColor *result[2];
    for(int pass=0;pass<2;pass++){
        NSMutableData *d=[NSMutableData dataWithLength:count*sizeof(simd_float4)];simd_float4 *p=d.mutableBytes;
        for(NSUInteger i=0;i<count;i++)p[i]=(simd_float4){pass,pass,pass,1};
        SCNGeometrySource *c=[SCNGeometrySource geometrySourceWithData:d semantic:SCNGeometrySourceSemanticColor vectorCount:count floatComponents:YES componentsPerVector:4 bytesPerComponent:4 dataOffset:0 dataStride:16];
        SCNGeometry *g=[SCNGeometry geometryWithSources:[plane.geometrySources arrayByAddingObject:c] elements:plane.geometryElements];g.materials=@[glow];tile.geometry=g;
        [SCNTransaction flush];NSImage *im=[r snapshotAtTime:1 withSize:NSMakeSize(32,32) antialiasingMode:SCNAntialiasingModeNone];
        NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:im.TIFFRepresentation];result[pass]=[[bmp colorAtX:16 y:16] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];CHECK(result[pass]);
    }
    printf("ACTUAL hull Glow under black and white reflected vertex light: %.3f %.3f %.3f / %.3f %.3f %.3f\n",result[0].redComponent,result[0].greenComponent,result[0].blueComponent,result[1].redComponent,result[1].greenComponent,result[1].blueComponent);
    CHECK(result[0].blueComponent>.3&&fabs(result[0].redComponent-result[1].redComponent)<.015&&fabs(result[0].greenComponent-result[1].greenComponent)<.015&&fabs(result[0].blueComponent-result[1].blueComponent)<.015);
}
static void CheckHullGrid(DWorld *w,DRenderer *r,BOOL inBerth,BOOL testGlow) {
    NSArray<ShipView *> *views=[r valueForKey:@"ships"];NSArray<DHullGridLight *> *lights=[r valueForKey:@"shipLighting"];
    CHECK(views.count==w.craft.count&&lights.count==views.count);
    id<WorldIlluminationV1> world=nil;
    if(inBerth){
        id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world") interface:@protocol(WorldLoaderV1) version:1 error:NULL];
        id<WorldAssetV1> asset=[loader loadWorldAtURL:FSURL(@"maps",w.interior,@"bsp") unitsPerMeter:32 error:NULL];CHECK([asset conformsToProtocol:@protocol(WorldIlluminationV1)]);world=(id<WorldIlluminationV1>)asset;
    }
    NSUInteger visible=0,proven=0,variation=0;SCNMaterial *glow=nil;
    NSMutableArray *revisions=[NSMutableArray array];
    for(NSUInteger i=0;i<w.craft.count;i++){
        DCraft *ship=w.craft[i];ShipView *view=views[i];DHullGridLight *light=lights[i];[revisions addObject:@(light.revision)];
        BOOL local=inBerth&&ship.parked&&[ship.station isEqual:w.interior];
        CHECK(light.active==local);
        if(!local)continue;
        visible++;SCNGeometry *g=view.model.geometry;SCNGeometrySource *p=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject,*n=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject,*c=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        SCNGeometry *authored=[ShipView geometryForDefinition:view.definition];SCNGeometrySource *a=[authored geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        CHECK(light.vertexCount>0&&light.probeCount>0&&light.probeCount<=light.vertexCount&&c.vectorCount==p.vectorCount&&p.vectorCount==n.vectorCount&&light.vertexCount==c.vectorCount&&c.componentsPerVector==4&&c.floatComponents);
        for(SCNMaterial *mat in g.materials){CHECK([mat.lightingModelName isEqual:SCNLightingModelConstant]);if([mat.name isEqual:@"Glow"])glow=mat;}
        simd_float4x4 m=simd_mul(view.node.simdTransform,view.model.simdTransform);
        simd_float3x3 nm=simd_transpose(simd_inverse((simd_float3x3){(simd_float3){m.columns[0].x,m.columns[0].y,m.columns[0].z},(simd_float3){m.columns[1].x,m.columns[1].y,m.columns[1].z},(simd_float3){m.columns[2].x,m.columns[2].y,m.columns[2].z}}));
        float low=1,high=0;NSUInteger tested=0;
        for(NSUInteger j=0;j<c.vectorCount;j+=MAX((NSUInteger)1,(NSUInteger)c.vectorCount/1024)){
            simd_float3 v=Source3(p,j),normal=simd_normalize(simd_mul(nm,Source3(n,j)));
            simd_float4 pos=simd_mul(m,(simd_float4){v.x,v.y,v.z,1});WorldLightSample sample;
            if(![world sampleLightAt:(simd_float3){pos.x,pos.y,pos.z} result:&sample])continue;
            simd_float3 expected=simd_clamp(sample.ambient+sample.directed*fmaxf(0,simd_dot(normal,sample.direction)),(simd_float3){0},(simd_float3){1,1,1});
            simd_float4 original=SourceColour(a,j),actual=SourceColour(c,j);simd_float4 wanted={expected.x*original.x,expected.y*original.y,expected.z*original.z,original.w};
            CHECK(simd_length(actual-wanted)<.00015f);float y=simd_reduce_max((simd_float3){actual.x,actual.y,actual.z});low=fminf(low,y);high=fmaxf(high,y);tested++;proven++;
        }
        CHECK(tested>100);variation+=(high-low>.025f);
        printf("ACTUAL %s %s source %zu grid-colour vertices (%zu unique positions sampled), %zu independently verified, RGB max range %.3f..%.3f\n",w.interior.UTF8String,ship.identifier.UTF8String,(NSUInteger)c.vectorCount,light.probeCount,tested,low,high);
    }
    if(inBerth){
        CHECK(visible==[w parkedCraftAt:w.interior].count&&visible>0&&variation>0);
        // All parked hulls are stationary. A subsequent real renderer update
        // does not recook or allocate any grid-lit geometry.
        for(int tick=0;tick<6;tick++)[r sync:1.f/60 viewport:CGSizeMake(1280,720)];
        for(NSUInteger i=0;i<lights.count;i++)CHECK(lights[i].revision==[revisions[i] unsignedIntegerValue]);
        // Measure the full actual component's CPU rebuild cost at a real
        // parked hull pose: source provider interpolation, per-corner colour,
        // actual SceneKit geometry/material recreation. This is a conservative
        // isolated rebuild, not GPU time or a physical mobile FPS claim.
        for(NSUInteger i=0;i<lights.count;i++)if(lights[i].active){
            ShipView *view=views[i];DHullGridLight *grid=lights[i];
            simd_float4x4 transform=simd_mul(view.node.simdTransform,view.model.simdTransform);
            double sum=0,peak=0;for(int pass=0;pass<5;pass++){@autoreleasepool{
                [grid restoreExterior];CFAbsoluteTime start=CFAbsoluteTimeGetCurrent();
                [grid updateWithWorld:world localTransform:transform dt:0];double ms=(CFAbsoluteTimeGetCurrent()-start)*1000.;CHECK(grid.active);sum+=ms;peak=fmax(peak,ms);
            }}
            printf("ACTUAL grid rebuild CPU %s %s source %zu corners / %zu unique positions mean %.3fms max %.3fms (five isolated rebuilds, no GPU)\n",w.interior.UTF8String,w.craft[i].identifier.UTF8String,grid.vertexCount,grid.probeCount,sum/5.,peak);
        }
        if(testGlow){CHECK(glow);CheckHullEmit(glow);}
        printf("PASS %zu actual local hulls, %zu independent Q3 grid samples, stationary geometry reused on six native frames\n",visible,proven);
    }else puts("PASS all actual exterior hull material and geometry paths restored outside BSP");
}

#include "ParkingTransitWitness.h"
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication]; FSSetGame(@"Driftline"); EngineRegisterPackages(EngineRegistry.shared);
    DTrade *trade=[DTrade loadDefault:NULL]; CHECK(trade);
    DWorld *w=[[LightingTestWorld alloc] initWithTrade:trade];
    SCNScene *scene=[SCNScene scene]; SCNNode *cam=[SCNNode node]; cam.camera=[SCNCamera camera];
    SCNNode *root=scene.rootNode; [root addChildNode:cam];
    WorldScene *sw=[[WorldScene alloc] initWithParent:root];
    DRenderer *r=[[DRenderer alloc] initWithWorld:w scene:scene camera:cam parent:root worldScene:sw];
    CGSize view=CGSizeMake(1280,720);
    [r sync:0 viewport:view]; CheckScene(root,sw,YES,YES,YES); CheckSelfIllumination(sw); CheckHullGrid(w,r,YES,YES);
    DCraft *ship=[w craftNamed:w.trade.ledger.ship]; CHECK(ship);
    w.player.position=ship.position+(simd_float3){0,0,4}; [w step:1.f/60 input:(DInput){.confirm=true}];
    CHECK(w.aboard && [w.interior isEqual:@"ship"]);
    [r sync:0 viewport:view]; CheckScene(root,sw,YES,NO,YES);
    w.player.position=(simd_float3){0,.75f,26.4f}; [w step:1.f/60 input:(DInput){.confirm=true}]; CHECK(w.activity==DFlying);ParkingTransit(w);
    ship.position=(simd_float3){-500,300,-600}; [r sync:0 viewport:view]; CheckScene(root,sw,NO,NO,NO); CheckHullGrid(w,r,NO,NO);
    NSMutableDictionary *st=[[w careerState] mutableCopy];[st removeObjectForKey:@"fleetWorld"]; st[@"dock"]=@"helix"; st[@"lastDock"]=@"helix";
    CHECK([w loadCareer:st] && [w.interior isEqual:@"helix"]);
    [r sync:0 viewport:view]; CheckScene(root,sw,YES,NO,YES); CheckHullGrid(w,r,YES,NO);
    puts("PASS native lighting: 4 distinct frames (Drift -> cabin -> open space -> Helix), bounded lights, HUD-independent BSP lightmaps.");
    return 0;
} }
