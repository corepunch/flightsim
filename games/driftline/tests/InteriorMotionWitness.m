// A real native DMode board/airlock/disembark witness. Crossing coordinate
// frames on foot must never turn a spawn offset into walked distance. No
// player/crew pose override, no fabricated gate, no user career save.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "App.h"
#import "Render.h"
#import "Audio.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>

#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1); } } while(0)
#import "StationWalkWitness.h"

static NSURL *DisposableSave(id self,SEL sel) {
    static NSURL *url; static dispatch_once_t once;
    dispatch_once(&once,^{url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];});
    return url;
}
static id NoAudio(id self,SEL sel) { return nil; }
static void Step(id<LocalGameMode> mode,DWorld *world,ControlState input,InputAction actions) {
    [mode step:1.f/60 controls:input actions:actions];
    CHECK(mode.requiresPlayControls && world.activity==DOnFoot);
}
static SCNNode *PlayerNode(id view, DWorld *world) {
    NSDictionary *nodes=[view valueForKey:@"people"];
    SCNNode *node=nodes[world.player.identifier]; CHECK(node && !node.hidden);
    return node;
}
static void WalkInput(id<LocalGameMode> mode,DWorld *world,const simd_float3 *goals,size_t count) {
    WalkWithStep(world,goals,count,^(DInput input,size_t goal){
        (void)goal; ControlState control={0};control.leftX=input.move.x;control.leftY=input.move.y;
        Step(mode,world,control,0);
    });
}
static void Settle(id<LocalGameMode> mode,DWorld *world) {
    for (int i=0;i<30;i++) Step(mode,world,(ControlState){0},0);
}
static void Cross(id<LocalGameMode> mode,DWorld *world,id view,NSString *destination) {
    Settle(mode,world);
    DPerson *player=world.player;SCNNode *node=PlayerNode(view,world);
    NSDictionary *before=[DPeople animationReceipt:node];
    CHECK([before[@"semantic"]isEqual:@"idle"]&&[before[@"footContacts"]integerValue]==0);
    NSString *source=world.interior.copy;simd_float3 old=player.position;
    Step(mode,world,(ControlState){0},InputActionConfirm);
    CHECK([world.interior isEqual:destination]&&world.player==player&&PlayerNode(view,world)==node);
    NSDictionary *after=[DPeople animationReceipt:node];
    CHECK([before[@"provider"]isEqual:after[@"provider"]]);
    if(before[@"model"])CHECK([before[@"model"]isEqual:after[@"model"]]);
    float coordinateDelta=hypotf(player.position.x-old.x,player.position.z-old.z);
    CHECK(coordinateDelta>1&&fabsf(player.speed)<.001f);
    double phase=[after[@"phase"]doubleValue]-[before[@"phase"]doubleValue];
    if(phase<0)phase+=1;
    NSString *travel=after[@"sampleTravelMetres"]?[NSString stringWithFormat:@"%.6f",[after[@"sampleTravelMetres"]doubleValue]]:@"unreported";
    printf("ACTUAL crossing %s -> %s: coordinate delta %.3fm, semantic %s -> %s, contacts %ld, phase step %.6f, measured travel %s, epoch %lu -> %lu\n",
           source.UTF8String,destination.UTF8String,coordinateDelta,[before[@"semantic"]UTF8String],
           [after[@"semantic"]UTF8String],(long)[after[@"footContacts"]integerValue],phase,
           travel.UTF8String,(unsigned long)[before[@"interiorRevision"]unsignedIntegerValue],(unsigned long)[after[@"interiorRevision"]unsignedIntegerValue]);
    fflush(stdout);
    CHECK([after[@"semantic"]isEqual:@"idle"]&&[after[@"footContacts"]integerValue]==0&&phase>=0&&phase<.10);
    CHECK(before[@"interiorRevision"]&&after[@"interiorRevision"]&&after[@"sampleTravelMetres"]);
    CHECK([after[@"interiorRevision"]unsignedIntegerValue]>[before[@"interiorRevision"]unsignedIntegerValue]&&[after[@"sampleTravelMetres"]doubleValue]==0);
    Step(mode,world,(ControlState){0},0);
    CHECK(PlayerNode(view,world)==node&&[[DPeople animationReceipt:node][@"semantic"]isEqual:@"idle"]);
}
int main(int argc,char **argv) { @autoreleasepool {
    CHECK(argc==2);NSString *station=@(argv[1]);
    CHECK([station isEqual:@"drift"]||[station isEqual:@"freeport"]);
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    method_setImplementation(class_getInstanceMethod(DWorld.class,@selector(saveURL)),(IMP)DisposableSave);
    method_setImplementation(class_getClassMethod(GameAudio.class,@selector(shared)),(IMP)NoAudio);
    Class modeClass=[EngineRegistry.shared localGameMode:FSGame()];
    CHECK(modeClass&&[NSStringFromClass(modeClass)isEqual:@"DMode"]);
    CGSize size=CGSizeMake(940,680);id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();CHECK(gpu);
    SCNRenderer *metal=[SCNRenderer rendererWithDevice:gpu options:nil];CHECK(metal);
    SceneKitRefresh *refresh=[[SceneKitRefresh alloc]initWithRenderer:metal size:size];[refresh buildLocalWorld];
    id<LocalGameMode> mode=[[modeClass alloc]initWithRefresh:refresh size:size];CHECK(mode.requiresPlayControls);
    DWorld *world=[(id)mode valueForKey:@"world"];id view=[(id)mode valueForKey:@"renderer"];CHECK(world&&view);
    if(![station isEqual:@"drift"]){
        // Supported disposable career migration sets the initial actual dock.
        // No subsequent player/crew positioning is assigned by this witness.
        NSMutableDictionary *state=[world.careerState mutableCopy];[state removeObjectForKey:@"fleetWorld"];
        state[@"lastDock"]=station;state[@"dock"]=station;CHECK([world loadCareer:state]);
    }
    CHECK([world.interior isEqual:station]&&world.activity==DOnFoot&&!world.aboard);Settle(mode,world);
    if([station isEqual:@"drift"]){
        DCraft *ship=[world craftNamed:world.trade.ledger.ship];CHECK(ship&&ship.parked);
        simd_float3 p=[world boardingPointForCraft:ship];
        const simd_float3 goals[]={{0,0,45},{0,0,20},{0,0,p.z},p};
        WalkInput(mode,world,goals,sizeof(goals)/sizeof(*goals));
    }else{
        const simd_float3 goals[]={{0,0,0},{0,0,-5.7}};
        WalkInput(mode,world,goals,sizeof(goals)/sizeof(*goals));
    }
    Cross(mode,world,view,@"ship");CHECK(world.aboard);
    const simd_float3 cabin[]={{0,.65,7},{0,.65,10},{0,.65,7},{0,0,1.3}};
    WalkInput(mode,world,cabin,sizeof(cabin)/sizeof(*cabin));
    Cross(mode,world,view,station);CHECK(!world.aboard);
    printf("PASS ordinary native %s %s actual board/airlock and disembark, same node, no coordinate travel debt\n",
           station.UTF8String,[DPeople localPackRequested]?"external":"stock");
    return 0;
}}
