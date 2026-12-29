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
    NSArray *goals=route[@"goals"], *views=route[@"cameraDegrees"];
    CHECK(goals.count==17 && views.count==5);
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
    simd_float3 points[17];
    for(NSUInteger i=0;i<goals.count;i++){
        NSArray *g=goals[i];CHECK(g.count==3);
        points[i]=(simd_float3){[g[0] floatValue],[g[1] floatValue],[g[2] floatValue]};
    }
    float travel=0; NSUInteger captured=0;
    NSMutableArray *poses=[NSMutableArray array];
    for(NSUInteger i=0;i<goals.count;i++){
        travel+=WalkWithStep(w,points+i,1,^(DInput input,size_t idx){step(input);});
        if(i==7 || i==9 || i==11)CHECK([w.zoneName isEqual:@"driftline.zone.exchange"]);
        for(NSDictionary *v in views){
            if([v[@"goal"] unsignedIntegerValue]!=i)continue;
            NSArray *pair=v[@"degrees"];CHECK(pair.count==2);
            float yaw=[pair[0] floatValue]*M_PI/180, pitch=[pair[1] floatValue]*M_PI/180;
            step((DInput){.lookDelta={atan2f(sinf(yaw-w.lookYaw),cosf(yaw-w.lookYaw)),pitch-w.lookPitch}});
            for(int k=0;k<90;k++)step((DInput){0});
            NSDictionary *cast=[r valueForKey:@"people"];
            CHECK(cast.count==1+w.crew.count && cast.count>1);
            for(SCNNode *n in cast.allValues) CHECK([n.geometry isKindOfClass:SCNCapsule.class]);
            simd_float3 pos=refresh.cameraNode.simdWorldPosition;
            [poses addObject:@[@(pos.x),@(pos.y),@(pos.z),@(w.lookYaw),@(w.lookPitch)]];
            SaveEnvironmentFrame(shot,cast.allValues,ticks/60.+.00001,size,
                [out URLByAppendingPathComponent:[NSString stringWithFormat:@"environment-%02lu.png",(unsigned long)captured++]]);
        }
    }
    // The old Customs zone is the first-wins authored overlap at the ordinary
    // market approach. Gallery identity was checked at its actual camera goals.
    CHECK(captured==5 && travel>95 && [w.zoneName isEqual:@"driftline.zone.customs"]);
    [w step:1.f/60 input:(DInput){.market=true}]; CHECK(w.marketOpen);
    for(NSUInteger k=0;k<w.trade.commodities.count && ![w.trade.commodities[w.marketIndex].identifier isEqual:@"food"];k++){
        [w step:1.f/60 input:(DInput){.move={0,-1}}];[w step:1.f/60 input:(DInput){0}];
    }
    CHECK([w.trade.commodities[w.marketIndex].identifier isEqual:@"food"]);
    [w step:1.f/60 input:(DInput){.confirm=true}];
    CHECK([w.trade.ledger quantityOf:@"food" onShip:w.trade.ledger.ship]==1);
    [w step:1.f/60 input:(DInput){.back=true}];CHECK(!w.marketOpen);
    NSDictionary *receipt=@{@"mode":@"native public DWorld+DRenderer environment only",@"renderer":gpu.name,
        @"moveGoals":@(goals.count),@"travelMetres":@(travel),@"ticks":@(ticks),@"castExcluded":@(1+w.crew.count),@"camera":poses,@"marketFoodPurchased":@1,@"finalZone":w.zoneName};
    NSData *bytes=[NSJSONSerialization dataWithJSONObject:receipt options:NSJSONWritingPrettyPrinted error:nil];
    CHECK([bytes writeToURL:[out URLByAppendingPathComponent:@"native.json"] atomically:YES]);
    printf("PASS public Metal (%s), actual BSP, %.3f m, %lu ticks; every cast node and HUD excluded.\n",
           gpu.name.UTF8String,travel,(unsigned long)ticks);
    return 0;
} }
