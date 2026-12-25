#import <AppKit/AppKit.h>
#import "../cgame/BreachEnemyArt.h"
#import "../cgame/BreachMonster.h"
#import "ModelChecks.h"

// In the game this symbol uses the selected game bundle. The standalone
// witness points exactly the same factory at its caller-supplied models folder.
static NSURL *models;
static int loads;
NSURL *FSURL(NSString *dir,NSString *name,NSString *ext){
    Require([dir isEqual:@"models"]&&[ext isEqual:@"usdz"],@"Unexpected enemy asset lookup");
    ++loads;
    return [models URLByAppendingPathComponent:[name stringByAppendingPathExtension:ext]];
}
static uint64_t Pose(id<BreachActorView> a){
    SCNNode *mesh=[a.node childNodeWithName:@"Armor" recursively:YES];
    uint64_t h=1469598103934665603ull;
    for(SCNNode *n in mesh.skinner.bones){
        simd_float4x4 mat=n.simdTransform;
        for(int i=0;i<4;i++)for(int j=0;j<4;j++){
            float v=mat.columns[i][j]; Require(isfinite(v),@"%@ nonfinite bone",n.name);
            h^=(uint32_t)lrintf(v*65536.f);h*=1099511628211ull;
        }
    }
    return h;
}
static void Step(id<BreachActorView> a,float x,float z,float yaw,BOOL moving,BOOL attack){
    [a poseX:x z:z angle:yaw moving:moving attack:attack dt:1.f/60]; (void)Pose(a);
}
static NSArray *Roles(void){return @[@"sentry",@"skitter",@"roller",@"titan",@"lantern",@"clamp",@"prism",@"burrower",@"harrier",@"regent"];}
static void Validate(BreachEnemyArt *factory){
    const int counts[]={2112,236,180,656,548,1248,636,956,276,1204};
    const int joints[]={13,5,1,13,4,11,4,5,5,16};
    Require(![factory prepareRole:@"not-a-role"]&&![factory actorForRole:@""],@"Unknown role silently substituted");
    for(NSUInteger i=0;i<Roles().count;i++) @autoreleasepool {
        NSString *r=Roles()[i];
        Require([factory prepareRole:r],@"%@ cannot prepare",r);
        id<BreachActorView> a=[factory actorForRole:r], b=[factory actorForRole:r];
        SCNNode *armor=[a.node childNodeWithName:@"Armor" recursively:YES];
        SCNNode *other=[b.node childNodeWithName:@"Armor" recursively:YES];
        Require(a && b && a!=b && armor.geometry && armor.skinner.bones.count==joints[i],@"%@ joint/actor mismatch",r);
        NSInteger tris=0; for(SCNGeometryElement *e in armor.geometry.geometryElements) tris+=e.primitiveCount;
        Require(tris==counts[i],@"%@ expected %d triangles, got %ld",r,counts[i],(long)tris);
        Require(armor.skinner.baseGeometry==other.skinner.baseGeometry && armor.geometry.firstMaterial.diffuse.contents!=nil,
                @"%@ geometry duplicated or missing atlas",r);
        for(NSUInteger j=0;j<armor.skinner.bones.count;j++)
            Require(armor.skinner.bones[j]!=other.skinner.bones[j],@"%@ shares a mutable joint",r);
        Step(a,0,0,0,NO,NO);Step(b,3,4,0,NO,NO);uint64_t frozen=Pose(b);
        for(int frame=0;frame<24;frame++)Step(a,0,0,0,NO,NO);
        uint64_t idle=Pose(a);
        float z=0;
        for(int t=0;t<42;t++){z+=.012f;Step(a,0,z,0,YES,NO);}
        for(int t=0;t<42;t++){z+=.036f;Step(a,0,z,.016f*t,YES,NO);}
        uint64_t moving=Pose(a);
        for(int t=0;t<16;t++)Step(a,0,z,.66f+t*.05f,NO,NO);
        for(int t=0;t<14;t++)Step(a,0,z,1.42,NO,YES);
        uint64_t attack=Pose(a);
        [a reactToHit:NO];for(int t=0;t<4;t++)Step(a,0,z,1.42,NO,NO);
        Require(!a.keepsFallPose&&Pose(a)!=attack,@"%@ did not react to impact",r);
        for(int t=0;t<24;t++)Step(a,0,z,1.42,NO,NO);
        [a reactToHit:YES];for(int t=0;t<26;t++)Step(a,0,z,1.42,NO,NO);
        Require(a.keepsFallPose&&Pose(a)!=idle,@"%@ lost its death animation",r);
        for(int t=0;t<51;t++)Step(a,0,z,1.42,NO,NO);
        Require(a.node.opacity==0&&!a.keepsFallPose&&Pose(b)==frozen,@"%@ death/independent-clone failure",r);
        Require(i<4||(idle!=moving && moving!=attack),@"%@ movement/attack unchanged",r);
        printf("%s: %ld tris, %lu independent joints, shared geometry, walk/run/turn/windup/impact/death OK\n",
               r.UTF8String,(long)tris,(unsigned long)armor.skinner.bones.count);
    }
    Require(loads==10,@"Expected exactly ten native loads for twenty actors; got %d",loads);
}
static void Capture(BreachEnemyArt *factory,NSString *folder){
    [NSApplication sharedApplication];
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:nil options:nil];
    Require(renderer && renderer.device,@"Native Metal renderer unavailable; no visual evidence");
    SCNScene *scene=[SCNScene scene];renderer.scene=scene;
    scene.background.contents=[NSColor colorWithRed:.055 green:.070 blue:.09 alpha:1];
    SCNNode *root=scene.rootNode,*camera=[SCNNode node];camera.camera=[SCNCamera camera];
    camera.camera.usesOrthographicProjection=YES;camera.camera.orthographicScale=3.0;
    camera.simdPosition=(simd_float3){1.2,7.9,9.3};
    [camera lookAt:SCNVector3Make(0,.35,0)];[root addChildNode:camera];renderer.pointOfView=camera;
    SCNNode *key=[SCNNode node];key.light=[SCNLight light];key.light.type=SCNLightTypeDirectional;
    key.light.intensity=1100;key.simdPosition=(simd_float3){-4,9,6};[key lookAt:SCNVector3Make(0,0,0)];[root addChildNode:key];
    SCNNode *fill=[SCNNode node];fill.light=[SCNLight light];fill.light.type=SCNLightTypeAmbient;
    fill.light.color=[NSColor colorWithRed:.72 green:.79 blue:.90 alpha:1];fill.light.intensity=410;[root addChildNode:fill];
    NSMutableArray *actors=[NSMutableArray array];
    for(int i=0;i<10;i++){
        float x=(i%5-2)*1.5f,z=(i/5-.5f)*1.9f;
        SCNBox *tile=[SCNBox boxWithWidth:1.45 height:.06 length:1.45 chamferRadius:.02];
        tile.firstMaterial.diffuse.contents=[NSColor colorWithRed:.19 green:.22 blue:.24 alpha:1];
        SCNNode *pad=[SCNNode nodeWithGeometry:tile];pad.simdPosition=(simd_float3){x,-.03,z};[root addChildNode:pad];
        id<BreachActorView> actor=[factory actorForRole:Roles()[i]];[actors addObject:actor];[root addChildNode:actor.node];
    }
    for(int frame=0;frame<=96;frame++){
        for(int i=0;i<10;i++){
            float x=(i%5-2)*1.5f,z=(i/5-.5f)*1.9f;
            Step(actors[i],x,z+.14f*sinf(frame*.06f),.2f+sinf(frame*.04f)*.43f,frame<48,frame>=64);
        }
        if(frame==24||frame==76){
            [SCNTransaction flush];
            NSImage *img=[renderer snapshotAtTime:frame/60. withSize:CGSizeMake(1160,628) antialiasingMode:SCNAntialiasingModeMultisampling4X];
            NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:[img CGImageForProposedRect:NULL context:nil hints:nil]];
            NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            Require(png.length>12000 && [png writeToFile:[folder stringByAppendingPathComponent:frame==24?@"advance.png":@"windup.png"] atomically:YES],@"No substantive native render");
        }
    }
}
int main(int argc,char **argv){@autoreleasepool {
    Require(argc==2||argc==3,@"usage: check-campaign-rigs models [snapshot-dir]");
    models=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    BreachEnemyArt *factory=[BreachEnemyArt new];Validate(factory);
    if(argc==3)Capture(factory,@(argv[2]));
    return 0;
}}
