#import <AppKit/AppKit.h>
#import "../cgame/BreachEnemyArt.h"
#import "../cgame/BreachMonster.h"
#import "ModelChecks.h"
#import "../cgame/BreachCampaignRig.h"
#import "../../../plugins/locomotion/Locomotion.h"
#include "../cgame/BreachCampaignStances.inc"
#include "../cgame/BreachAttackMotion.h"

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
static NSArray *Roles(void){return @[@"sentry",@"skitter",@"roller",@"titan",@"lantern",@"clamp",@"prism",@"burrower",@"harrier",@"regent",@"crawler"];}
// The exact pointed shin tips are validated against the USD vertex weights by
// the portable test. Follow those same tips through SceneKit's real hierarchy.
static void CheckContact(id<BreachActorView> a,NSString *role) {
    NSArray *walking=@[@"clamp",@"prism",@"burrower",@"regent",@"crawler"];NSUInteger which=[walking indexOfObject:role];
    if(which==NSNotFound)return;
    const BreachCampaignMorph morph[]={BreachClamp,BreachPrism,BreachBurrower,BreachRegent,BreachCrawler};
    LocomotionGaitConfig config=Stances[morph[which]];const simd_float3 *feet=config.stance;
    int count=config.legCount,plantedFrames=0;
    Require(count==4,@"%@ does not have exactly four planted feet",role);
    SCNNode *bones[4]={};simd_float3 tips[4];BreachMonster *monster=(BreachMonster *)a;
    for(int j=0;j<count;j++){
        bones[j]=[monster.body childNodeWithName:[NSString stringWithFormat:@"Lower%d",j] recursively:YES];
        tips[j]=feet[j]-monster.body.simdPosition-bones[j].simdPosition;
    }
    for(int t=0;t<132;t++){
        float z=t<30?0:(t<75?(t-30)*.012f:.54f+(t-75)*.028f);
        Step(a,0,z,t<55?0:(t-55)*.018f,t>30,t>108);
        int planted=0;
        for(int j=0;j<count;j++){
            simd_float3 p=[bones[j] simdConvertPosition:tips[j] toNode:nil];
            Require(isfinite(p.y)&&p.y>=-.003f,@"%@ foot %d below deck %.4f",role,j,p.y);
            if(fabsf(p.y)<.003f)planted++;
        }
        Require(planted>=count-2,@"%@ lost its stance feet on frame %d",role,t);plantedFrames++;
    }
    printf("%s: planted contact over %d real native frames\n",role.UTF8String,plantedFrames);
}
static void CheckAttack(id<BreachActorView> a,NSString *role){
    NSArray *melee=@[@"roller",@"titan",@"clamp",@"burrower",@"harrier",@"regent",@"crawler"];
    BreachMonster *monster=(BreachMonster *)a;
    if ([role isEqual:@"prism"]) {
        for(int i=0;i<80;i++)Step(a,0,0,0,NO,YES);
        SCNNode *iris=[monster.body childNodeWithName:@"Iris" recursively:YES];
        float hold=iris.simdEulerAngles.x;
        Require(hold<-.10f,@"Prism lost its held charge");
        [monster releaseCast];Step(a,0,0,0,NO,NO);
        Require(iris.simdEulerAngles.x>.12f,@"Prism discharge did not release its charged iris");
        for(int i=0;i<40;i++)Step(a,0,0,0,NO,NO);
        Require(fabsf(iris.simdEulerAngles.x)<.02f,@"Prism failed to recover");
        for(int i=0;i<40;i++)Step(a,0,0,0,NO,YES);
        Step(a,0,0,0,NO,NO);
        Require(iris.simdEulerAngles.x<0,@"A canceled charge faked a discharge");
        printf("prism: charge hold, confirmed discharge and cancel/recover distinct\n");
        return;
    }
    if(![melee containsObject:role])return;
    NSString *markerName=[@{@"clamp":@"JawL", @"burrower":@"PalpL", @"harrier":@"Gaster",
                           @"regent":@"FangL", @"crawler":@"JawL"} objectForKey:role];
    SCNNode *marker=markerName?[monster.body childNodeWithName:markerName recursively:YES]:monster.body;
    // Settle all gait contacts. Observe real native joint transforms rather
    // than comparing only an animation timer or accepting any differing pose.
    for(int t=0;t<45;t++)Step(a,0,0,0,NO,NO);
    SCNVector3 rest=marker.eulerAngles;
    const float z0=monster.body.simdPosition.z;
    [a poseX:0 z:0 angle:0 moving:NO attack:YES dt:0];
    for(int t=0;t<7;t++)Step(a,0,0,0,NO,YES);
    float back=monster.body.simdPosition.z;
    SCNVector3 wind=marker.eulerAngles;
    for(int t=7;t<12;t++)Step(a,0,0,0,NO,YES);
    float forward=monster.body.simdPosition.z;
    SCNVector3 strike=marker.eulerAngles;
    if(markerName){
        simd_float3 delta={wind.x-strike.x,wind.y-strike.y,wind.z-strike.z};
        Require(simd_length(delta)>.23f,@"%@ has no distinct attack-specific joint stroke",role);
    }
    Require([role isEqual:@"harrier"] || forward-back>.052f,@"%@ lack a contact thrust",role);
    for(int t=12;t<30;t++)Step(a,0,0,0,NO,YES);
    Step(a,0,0,0,NO,NO);
    for(int t=0;t<36;t++)Step(a,0,0,0,NO,NO);
    SCNVector3 recover=marker.eulerAngles;
    Require(fabsf(monster.body.simdPosition.z-z0)<.075f,@"%@ did not recover its neutral stance",role);
    if(markerName)Require(fabsf(rest.y-recover.y)<.13f,@"%@ did not recover its jaw/wing stroke",role);
    printf("%s: anticipation %.3f, contact %.3f, recovered %.3f native body Z; no root displacement\n",
           role.UTF8String,back,forward,monster.body.simdPosition.z);
    Require(simd_length(a.node.simdPosition)<1e-5f,@"%@ art modified the authoritative world anchor",role);
}
static const int Sides[]={1,1,1,2,1,2,1,2,1,3,1};
static void Validate(BreachEnemyArt *factory){
    const int counts[]={2112,236,180,656,532,1240,1194,1290,798,1582,1150};
    const int joints[]={13,5,1,13,5,11,13,13,6,12,11};
    Require(![factory prepareRole:@"not-a-role"]&&![factory actorForRole:@""],@"Unknown role silently substituted");
    for(NSUInteger i=0;i<Roles().count;i++) @autoreleasepool {
        NSString *r=Roles()[i];
        Require([factory prepareRole:r],@"%@ cannot prepare",r);
        for(int n=1;n<=3;n++)if(n!=Sides[i])
            Require(![factory actorForRole:r footprintSide:n],@"%@ rendered with illegal %dx%d footprint",r,n,n);
        id<BreachActorView> a=[factory actorForRole:r footprintSide:Sides[i]], b=[factory actorForRole:r footprintSide:Sides[i]];
        SCNNode *armor=[a.node childNodeWithName:@"Armor" recursively:YES];
        SCNNode *other=[b.node childNodeWithName:@"Armor" recursively:YES];
        Require(a && b && a!=b && armor.geometry && armor.skinner.bones.count==joints[i],@"%@ joint/actor mismatch",r);
        NSInteger tris=0; for(SCNGeometryElement *e in armor.geometry.geometryElements) tris+=e.primitiveCount;
        Require(tris==counts[i],@"%@ expected %d triangles, got %ld",r,counts[i],(long)tris);
        Require(armor.skinner.baseGeometry==other.skinner.baseGeometry && armor.geometry.firstMaterial.diffuse.contents!=nil,
                @"%@ geometry duplicated or missing atlas",r);
        for(NSUInteger j=0;j<armor.skinner.bones.count;j++)
            Require(armor.skinner.bones[j]!=other.skinner.bones[j],@"%@ shares a mutable joint",r);
        CheckContact(a,r);
        Step(a,0,0,0,NO,NO);Step(b,3,4,0,NO,NO);uint64_t frozen=Pose(b);
        CheckAttack(a,r);
        if([r isEqual:@"prism"]){
            simd_float3 eye=[((BreachMonster *)a).aimNode simdConvertPosition:(simd_float3){0,0,0} toNode:a.node];
            Require(eye.y>.7f,@"Prism targeting the floor instead of its optical crown");
        }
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
    Require(loads==11,@"Expected exactly eleven native loads for twenty-two actors; got %d",loads);
}
static void Capture(BreachEnemyArt *factory,NSString *folder){
    [NSApplication sharedApplication];
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:nil options:nil];
    Require(renderer && renderer.device,@"Native Metal renderer unavailable; no visual evidence");
    SCNScene *scene=[SCNScene scene];renderer.scene=scene;
    scene.background.contents=[NSColor colorWithRed:.055 green:.070 blue:.09 alpha:1];
    SCNNode *root=scene.rootNode,*camera=[SCNNode node];camera.camera=[SCNCamera camera];
    camera.camera.usesOrthographicProjection=YES;camera.camera.orthographicScale=5.04;
    camera.simdPosition=(simd_float3){.65,10.6,10.1};
    [camera lookAt:SCNVector3Make(0,.35,0)];[root addChildNode:camera];renderer.pointOfView=camera;
    SCNNode *key=[SCNNode node];key.light=[SCNLight light];key.light.type=SCNLightTypeDirectional;
    key.light.intensity=1100;key.simdPosition=(simd_float3){-4,9,6};[key lookAt:SCNVector3Make(0,0,0)];[root addChildNode:key];
    SCNNode *fill=[SCNNode node];fill.light=[SCNLight light];fill.light.type=SCNLightTypeAmbient;
    fill.light.color=[NSColor colorWithRed:.72 green:.79 blue:.90 alpha:1];fill.light.intensity=410;[root addChildNode:fill];
    // Every ground square is one real 1.5m cell. Enemies and floors use the same
    // world metres. Do not frame-fit the boss into the small units' tile.
    const simd_float2 centers[]={ {-5.85,-2.65},{-4.35,-2.65},{-2.85,-2.65},{5.40,-2.4},
        {-1.35,-2.65},{-4.80,1.35},{.15,-2.65},{-1.55,1.35},{1.65,-2.65},{2.55,1.95},{3.15,-2.65} };
    NSMutableArray *actors=[NSMutableArray array];
    for(int i=0;i<11;i++){
        float x=centers[i].x,z=centers[i].y;
        SCNBox *tile=[SCNBox boxWithWidth:1.45 height:.06 length:1.45 chamferRadius:.02];
        tile.firstMaterial.diffuse.contents=[NSColor colorWithRed:.19 green:.22 blue:.24 alpha:1];
        for(int u=0;u<Sides[i];u++)for(int v=0;v<Sides[i];v++){
            SCNNode *pad=[SCNNode nodeWithGeometry:tile];
            pad.simdPosition=(simd_float3){x+(u-(Sides[i]-1)*.5f)*1.5f,-.03,z+(v-(Sides[i]-1)*.5f)*1.5f};
            [root addChildNode:pad];
        }
        id<BreachActorView> actor=[factory actorForRole:Roles()[i] footprintSide:Sides[i]];[actors addObject:actor];[root addChildNode:actor.node];
    }
    for(int frame=0;frame<=108;frame++){
        for(int i=0;i<11;i++){
            float x=centers[i].x,z=centers[i].y;
            if(i==6&&frame==76)[(BreachMonster *)actors[i] releaseCast];
            Step(actors[i],x,z+.14f*sinf(frame*.06f),.2f+sinf(frame*.04f)*.43f,frame<48,
                 i==6?frame>=30&&frame<76:frame>=64&&frame<93);
        }
        if(frame==24||frame==71||frame==76||frame==93){
            [SCNTransaction flush];
            NSImage *img=[renderer snapshotAtTime:frame/60. withSize:CGSizeMake(1460,900) antialiasingMode:SCNAntialiasingModeMultisampling4X];
            NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:[img CGImageForProposedRect:NULL context:nil hints:nil]];
            NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            Require(png.length>12000 && [png writeToFile:[folder stringByAppendingPathComponent:frame==24?@"advance.png":frame==71?@"windup.png":frame==76?@"contact.png":@"recover.png"] atomically:YES],@"No substantive native render");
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
