// Public native environment review. Do not initialize DMode without its
// licensed crew pack or replace DMode's release startup checks. Drive the
// actual DWorld controller and DRenderer instead. No person is drawn.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "Render.h"
#import "World.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#define CHECK(e) do { if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);} } while(0)
#import "StationWalkWitness.h"
#import "EnvironmentFrame.h"

int main(int argc, char **argv) { @autoreleasepool {
    CHECK(argc==3);
    [NSApplication sharedApplication];
    NSURL *out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;
    CHECK([fm createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSData *src=[NSData dataWithContentsOfFile:@(argv[1])];
    NSDictionary *route=[NSJSONSerialization JSONObjectWithData:src options:0 error:NULL];
    CHECK([route[@"station"] isEqual:@"drift"] && [route[@"captureEnvironment"] boolValue]);
    NSArray *goals=route[@"goals"], *views=route[@"views"];
    CHECK(goals.count==14 && views.count==2);
    FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    CHECK(![DPeople localPackRequested]);
    // The test bundle is staged from this public checkout, not a local app.
    NSURL *dir=[NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"games/driftline/data/people"];
    NSArray *peopleFiles=[fm contentsOfDirectoryAtURL:dir includingPropertiesForKeys:nil options:0 error:NULL];
    for(NSURL *u in peopleFiles) CHECK([u.lastPathComponent isEqual:@"motions.json"]);
    id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();
    if(!gpu){fprintf(stderr,"No Metal device; cannot produce native environment screenshots.\n");return 77;}
    const CGSize size={1280,720};
    SCNRenderer *shot=[SCNRenderer rendererWithDevice:gpu options:nil];CHECK(shot);
    SceneKitRefresh *refresh=[[SceneKitRefresh alloc]initWithRenderer:shot size:size];[refresh buildLocalWorld];
    DTrade *trade=[DTrade loadDefault:NULL];CHECK(trade);
    NSURL *save=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([fm createDirectoryAtURL:save withIntermediateDirectories:YES attributes:nil error:NULL]);
    DWorld *w=[[DWorld alloc]initWithTrade:trade saveDirectory:save];CHECK(w);
    CHECK([w.interior isEqual:@"drift"] && w.activity==DOnFoot);
    DRenderer *r=[[DRenderer alloc]initWithWorld:w scene:refresh.scene camera:refresh.cameraNode
                     parent:refresh.localWorld worldScene:refresh.worldScene device:gpu];
    if(r.stationLoadError)fprintf(stderr,"Native renderer: %s\n",r.stationLoadError.UTF8String);
    CHECK(!r.stationLoadError && refresh.worldScene.renderer && refresh.worldScene.renderer.node);
    [refresh enablePracticalBloomWithScene:nil];
    shot.scene=refresh.scene;shot.pointOfView=refresh.cameraNode;
    __block NSUInteger ticks=0;
    void (^step)(DInput)=^(DInput input){
        [w step:1.f/60 input:input];[r sync:1.f/60 viewport:size];++ticks;
        CHECK([w.interior isEqual:@"drift"] && w.activity==DOnFoot && !r.stationLoadError);
    };
    for(int i=0;i<75;i++)step((DInput){0});
    simd_float3 points[14];
    for(NSUInteger i=0;i<goals.count;i++){
        NSArray *g=goals[i];CHECK(g.count==3);
        points[i]=(simd_float3){[g[0] floatValue],[g[1] floatValue],[g[2] floatValue]};
    }
    float travel=0;NSUInteger captured=0;
    NSMutableArray *poses=[NSMutableArray array],*goalReceipts=[NSMutableArray array];
    for(NSUInteger i=0;i<goals.count;i++){
        travel+=WalkWithStep(w,points+i,1,^(DInput input,size_t idx){step(input);});
        simd_float3 player=w.player.position;
        [goalReceipts addObject:@[@(player.x),@(player.y),@(player.z),w.zoneName]];
        for(NSDictionary *v in views){
            if([v[@"goal"] unsignedIntegerValue]!=i)continue;
            CHECK([w.zoneName isEqual:@"driftline.zone.cargo"]);
            NSArray *target=v[@"target"];CHECK(target.count==3);
            simd_float3 d=(simd_float3){[target[0] floatValue],[target[1] floatValue],[target[2] floatValue]}-player;
            // Exactly the previous genuine PropWitness receiving/loader
            // target and ordinary look pitch. Collision may move the camera;
            // require identical real camera transforms in all cold runs.
            float yaw=atan2f(d.x,d.z),pitch=-.03f;
            step((DInput){.lookDelta={atan2f(sinf(yaw-w.lookYaw),cosf(yaw-w.lookYaw)),pitch-w.lookPitch}});
            for(int k=0;k<120;k++)step((DInput){0});
            NSDictionary *cast=[r valueForKey:@"people"];
            CHECK(cast.count==1+w.crew.count && cast.count>1);
            for(SCNNode *n in cast.allValues) CHECK([n.geometry isKindOfClass:SCNCapsule.class]);
            simd_float3 pos=refresh.cameraNode.simdWorldPosition;
            simd_float4x4 transform=refresh.cameraNode.simdWorldTransform;
            NSMutableArray *matrix=[NSMutableArray array];
            for(int column=0;column<4;column++)for(int row=0;row<4;row++)
                [matrix addObject:@(transform.columns[column][row])];
            [poses addObject:@{@"position":@[@(pos.x),@(pos.y),@(pos.z)],@"yaw":@(w.lookYaw),@"pitch":@(w.lookPitch),
                @"cameraColumnMajor":matrix,@"fieldOfView":@(refresh.cameraNode.camera.fieldOfView),
                @"projectionDirection":@(refresh.cameraNode.camera.projectionDirection),@"file":v[@"file"]}];
            SaveEnvironmentFrame(shot,cast.allValues,ticks/60.+.00001,size,[out URLByAppendingPathComponent:v[@"file"]]);
            captured++;
        }
    }
    // Full unchanged receiving walk, loader look and ordinary return to the
    // hangar. All goals use actual normal move input and actual collision.
    CHECK(captured==2 && travel>45 && [w.zoneName isEqual:@"driftline.zone.hangar"]);
    NSDictionary *receipt=@{@"mode":@"native public DWorld+DRenderer freight environment only",@"renderer":gpu.name,
        @"moveGoals":@(goals.count),@"travelMetres":@(travel),@"ticks":@(ticks),@"castExcluded":@(1+w.crew.count),
        @"camera":poses,@"goalReceipts":goalReceipts,@"finalZone":w.zoneName};
    NSData *bytes=[NSJSONSerialization dataWithJSONObject:receipt options:NSJSONWritingPrettyPrinted error:nil];
    CHECK([bytes writeToURL:[out URLByAppendingPathComponent:@"native.json"] atomically:YES]);
    printf("PASS public Metal (%s), actual receiving/loader/return walk, %.3f m, %lu ticks; every cast node and HUD excluded.\n",
           gpu.name.UTF8String,travel,(unsigned long)ticks);
    return 0;
} }
