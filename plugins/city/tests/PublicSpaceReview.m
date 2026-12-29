#import "Review.h"

// Native render review for the actual cooked HPR5 public-space kit. Keep all
// captures outside version control; the editable Scener prefabs are source.
static void Capture(SCNGeometry *mesh, NSString *name, NSURL *out, BOOL far) {
    SCNNode *object=[SCNNode nodeWithGeometry:mesh];
    SCNVector3 low,high;
    ReviewRequire([object getBoundingBoxMin:&low max:&high],@"Empty public space prop");
    vector_float3 lo=SCNVector3ToFloat3(low),hi=SCNVector3ToFloat3(high),center=(lo+hi)*.5f;
    float length=fmaxf(hi.x-lo.x,fmaxf(hi.y-lo.y,hi.z-lo.z));
    SCNScene *scene=[SCNScene scene];
    scene.background.contents=[NSColor colorWithRed:.72 green:.80 blue:.84 alpha:1];
    [scene.rootNode addChildNode:object];
    SCNNode *ground=[SCNNode nodeWithGeometry:[SCNFloor floor]];ground.position=SCNVector3Make(0,-.018f,0);
    ((SCNFloor *)ground.geometry).reflectivity=0;
    ground.geometry.materials=@[LCArchitecturePhoto(@"photo_concrete",YES)];
    [scene.rootNode addChildNode:ground];
    SCNNode *ambient=[SCNNode node];ambient.light=[SCNLight light];ambient.light.type=SCNLightTypeAmbient;
    ambient.light.color=[NSColor colorWithWhite:.60 alpha:1];[scene.rootNode addChildNode:ambient];
    SCNNode *sun=[SCNNode node];sun.light=[SCNLight light];sun.light.type=SCNLightTypeDirectional;sun.light.intensity=980;
    sun.light.castsShadow=YES;sun.light.shadowRadius=2;sun.light.shadowSampleCount=8;sun.light.orthographicScale=length*2.7;
    sun.light.maximumShadowDistance=45;sun.light.shadowColor=[NSColor colorWithWhite:0 alpha:.45];
    sun.simdPosition=center+LC3(-8,14,10)*length;[sun lookAt:SCNVector3FromFloat3(center)];[scene.rootNode addChildNode:sun];
    SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.fieldOfView=38;
    camera.simdPosition=center+LC3(-1.04f,.59f,1.58f)*length;[camera lookAt:SCNVector3FromFloat3(center)];
    [scene.rootNode addChildNode:camera];
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"Metal unavailable");
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];r.scene=scene;r.pointOfView=camera;
    NSImage *image=[r snapshotAtTime:0 withSize:CGSizeMake(600,400) antialiasingMode:SCNAntialiasingModeMultisampling4X];
    ReviewSavePNG([NSBitmapImageRep imageRepWithData:image.TIFFRepresentation],
                  [out URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.png",name,far?@"far":@"near"]]);
}

// Verify the actual cooked fixture transforms and model IDs, not a second
// artist-only scene. SceneKit culling is not needed to inspect mounted nodes.
static void ValidateMap(HWorld *world,LCCityMap *city,NSArray<NSString *> *names,NSDictionary *meshes) {
    NSMutableDictionary<NSString *,LCFixture *> *chosen=[NSMutableDictionary dictionary];
    float maxGrade=0;
    for (NSInteger k=0;k<LCSurveyGridCount(city.grid);k++) for (LCFixture *f in [city fixturesForKey:k]) {
        if (f.kind!=LCFixtureDecoration || ![names containsObject:f.decorationName]) continue;
        float ground=[city surface:f.position.xz from:nil];
        maxGrade=fmaxf(maxGrade,fabsf(ground-f.position.y));
        ReviewRequire(fabsf(ground-f.position.y)<.45f,[NSString stringWithFormat:@"Floating or buried public space %@ at [%g,%g]: %g / %g",f.decorationName,f.position.x,f.position.z,f.position.y,ground]);
        if (!chosen[f.decorationName]) chosen[f.decorationName]=f;
    }
    ReviewRequire(chosen.count==names.count,@"Missing cooked public space fixture");
    WorldScene *worldScene; HRenderer *game=ReviewRenderer(world,&worldScene);
    for (NSString *name in names) @autoreleasepool {
        LCFixture *f=chosen[name];
        SCNNode *view=[SCNNode node];
        view.simdPosition=f.position+LC3(1,2.4,8);
        [view simdLookAt:f.position+LC3(0,1.3,0) up:LC3(0,1,0) localFront:LC3(0,0,-1)];
        simd_float4x4 pose=view.simdTransform;
        world.photoMode=YES; world.player.position=view.simdPosition.xz;
        BOOL found=NO;
        for (int i=0;i<180&&!found;i++) {
            [game updateWorld:world dt:1.f/60 viewport:CGSizeMake(640,384) cameraPose:&pose];
            for (SCNNode *cell in ReviewNodes(game.scene.rootNode,@"CityMap:fixtures")) for (SCNNode *node in cell.childNodes) {
                if (!simd_equal(node.simdPosition,f.position)) continue;
                if (ReviewTriangles(node.geometry)!=[meshes[name] integerValue]) continue;
                ReviewRequire(ReviewPlacement(city,node,NO),@"Public space fixture has wrong runtime rotation");
                ReviewRequire([node.geometry.firstMaterial.name hasPrefix:@"public-"],@"Wrong runtime public space mesh/material");
                found=YES;
            }
            if(!found)[NSThread sleepForTimeInterval:.01];
        }
        ReviewRequire(found,[NSString stringWithFormat:@"Unloaded %@ at [%g,%g]",name,f.position.x,f.position.z]);
        printf("Mounted %s %g,%g,%g\n",name.UTF8String,f.position.x,f.position.y,f.position.z);
    }
    BOOL illegal=[city blocks:(simd_float2){69,-16} radius:.1f altitude:2.8f travelHeight:nil];
    BOOL legal=[city blocks:(simd_float2){69,-6.6} radius:.1f altitude:1.9f travelHeight:nil];
    printf("Max public-space ground difference %.3fm; prior camera blocked %d, corrected camera blocked %d.\n",maxGrade,illegal,legal);
    ReviewRequire(!legal,@"Corrected street camera is in a solid");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==3 || argc==4,@"Usage: PublicSpaceReview MAP OUTPUT [--capture|--validate-map]");
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        LCStreetPropCatalog *props=[[LCStreetPropCatalog alloc] initWithRoots:city.roots];
        NSURL *out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL];
        NSArray<NSString *> *names=@[@"parkSlide",@"parkRoundabout",@"parkPergola",@"beachChanging",@"beachNet",@"dockForklift",@"dockFence",@"vendorCart"];
        NSDictionary *catalog;
        for (NSURL *root in city.roots) {
            NSData *data=[NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:@"street-props/decorations.json"]];
            if(data){catalog=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];break;}
        }
        ReviewRequire(catalog!=nil,@"Missing decoration catalog");
        NSMutableDictionary *counts=[NSMutableDictionary dictionary],*meshes=[NSMutableDictionary dictionary];
        BOOL capture=argc==4 && [@(argv[3]) isEqualToString:@"--capture"];
        BOOL validate=argc==4 && [@(argv[3]) isEqualToString:@"--validate-map"];
        for (NSDictionary *row in catalog[@"models"]) if ([names containsObject:row[@"name"]]) {
            NSString *name=row[@"name"];
            SCNGeometry *near=[props geometryNamed:name],*far=near.levelsOfDetail.firstObject.geometry;
            NSInteger a=ReviewTriangles(near),b=ReviewTriangles(far);
            ReviewRequire(a>b && b>0 && a<1250,@"Unexpected public space LOD budget");
            SCNVector3 low={0},high={0},lo2={0},hi2={0};
            ReviewRequire([near getBoundingBoxMin:&low max:&high] && [far getBoundingBoxMin:&lo2 max:&hi2],@"Invalid public space bounds");
            vector_float3 l=SCNVector3ToFloat3(low),h=SCNVector3ToFloat3(high);
            ReviewRequire(simd_length(l-SCNVector3ToFloat3(lo2))<.035f && simd_length(h-SCNVector3ToFloat3(hi2))<.035f,@"Public space LOD bounds changed");
            NSArray *half=row[@"half"];float width=[half[0] floatValue],depth=[half[1] floatValue],height=[row[@"height"] floatValue];
            ReviewRequire(fmaxf(fabsf(l.x),fabsf(h.x))<=width+.002f && fmaxf(fabsf(l.z),fabsf(h.z))<=depth+.002f &&
                          h.y<=height+.002f && l.y>=-.012f,@"Public space envelope misses mesh or ground");
            for (SCNGeometry *g in @[near,far]) for (SCNMaterial *m in g.materials)
                ReviewRequire(m.diffuse.contents!=nil && [m.name hasPrefix:@"public-"],@"Textured public-space material missing");
            counts[name]=@0; meshes[name]=@(a);
            printf("%s: %ld / %ld triangles, %lu material sections.\n",name.UTF8String,(long)a,(long)b,(unsigned long)near.geometryElementCount);
            if (capture) {Capture(near,name,out,NO);Capture(far,name,out,YES);}
        }
        for (NSInteger k=0;k<LCSurveyGridCount(city.grid);k++) for (LCFixture *f in [city fixturesForKey:k])
            if (f.kind==LCFixtureDecoration && counts[f.decorationName]) counts[f.decorationName]=@([counts[f.decorationName] integerValue]+1);
        printf("Actual map counts: %s\n",[[[counts description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "] UTF8String]);
        ReviewRequire(counts.count==names.count,@"Missing public-space model");
        if (validate) ValidateMap(world,city,names,meshes);
    }
}
