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
// Observe actual DMode cue requests without loading or playing any audio.
@interface CueRecorder : NSObject
@property(nonatomic,strong) NSMutableArray<NSString *> *cues;
@end
@implementation CueRecorder
- (void)shipThrottle:(float)throttle boost:(BOOL)boost alive:(BOOL)alive {}
- (void)frame:(float)dt flying:(BOOL)flying {}
- (void)play:(NSString *)name { if(name) [_cues addObject:name]; }
@end
static CueRecorder *Recorder;
static NSUInteger AudioTicks,AudioContacts,AudioSteps,OtherCues;
static NSInteger HeardCueSerial;
static id RecordAudio(id self,SEL sel) { return Recorder; }
@interface CrewRetirement : NSObject
@property(nonatomic,weak) SCNNode *root;
@property(nonatomic,weak) SCNGeometry *geometry;
@property(nonatomic,weak) SCNMaterial *material;
@end
@implementation CrewRetirement @end
static SCNGeometry *CrewGeometry(SCNNode *node) {
    if (node.geometry) return node.geometry;
    for (SCNNode *child in node.childNodes) {
        SCNGeometry *geometry=CrewGeometry(child);if (geometry) return geometry;
    }
    return nil;
}
static NSArray<CrewRetirement *> *ObserveCrewRetirement(DWorld *world,id view) {
    @autoreleasepool {
        NSDictionary *nodes=[view valueForKey:@"people"];
        NSMapTable *probes=[view valueForKey:@"probeMaterials"];
        NSMutableArray *weak=[NSMutableArray arrayWithCapacity:world.crew.count];
        for (DPerson *person in world.crew) {
            SCNNode *root=nodes[person.identifier];CHECK(root);
            CrewRetirement *entry=[CrewRetirement new];entry.root=root;
            // Before the first probe a stock clone may still intentionally
            // share its template's geometry. Observe actual independent
            // mounted geometry and materials only once that binding exists.
            NSArray *materials=[[probes objectForKey:root] valueForKey:@"materials"];
            if (materials.count) {entry.geometry=CrewGeometry(root);entry.material=materials.firstObject;}
            [weak addObject:entry];
        }
        return weak.copy;
    }
}
static void NoRetainedCrew(DWorld *world,id view,NSArray<CrewRetirement *> *old) {
    @autoreleasepool {
        NSDictionary *nodes=[view valueForKey:@"people"],*retired=[view valueForKey:@"retiredPeople"];
        NSMapTable *probes=[view valueForKey:@"probeMaterials"];
        NSMutableSet *live=[NSMutableSet setWithObject:world.player.identifier];
        for (DPerson *person in world.crew) [live addObject:person.identifier];
        CHECK(nodes.count==live.count);
        for (NSString *key in live) CHECK(nodes[key] && !retired[key] && ((SCNNode *)nodes[key]).parentNode);
        for (NSString *key in retired) CHECK(!nodes[key]);
        for (CrewRetirement *entry in old) if (entry.root) CHECK(!entry.root.parentNode && ![probes objectForKey:entry.root]);
    }
    // Native SceneKit can defer releasing submitted material/geometry until
    // its transaction commits. Drain it, not just the game's dictionary.
    for (NSUInteger i=0;i<8;i++) @autoreleasepool {
        [SCNTransaction flush];[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.025]];
        BOOL any=NO;for(CrewRetirement *entry in old) any|=(entry.root||entry.geometry||entry.material);
        if(!any)break;
    }
    for (CrewRetirement *entry in old) CHECK(!entry.root && !entry.geometry && !entry.material);
    printf("PASS %s owns only %lu live character roots; %lu retired actor visuals released\n",world.interior.UTF8String,(unsigned long)(world.crew.count+1),(unsigned long)old.count);
}

static void Step(id<LocalGameMode> mode,DWorld *world,ControlState input,InputAction actions) { @autoreleasepool {
    [Recorder.cues removeAllObjects];
    [mode step:1.f/60 controls:input actions:actions];
    CHECK(mode.requiresPlayControls && world.activity==DOnFoot);
    id view=[(id)mode valueForKey:@"renderer"];
    SCNNode *node=[view valueForKey:@"people"][world.player.identifier];
    NSDictionary *receipt=[DPeople animationReceipt:node];
    NSInteger expected=[receipt[@"footContacts"]integerValue];
    NSUInteger footsteps=0,other=0;
    for(NSString *cue in Recorder.cues) {
        if([cue isEqual:@"footstep"]) ++footsteps;
        else {++other;CHECK([cue isEqual:world.lastCue]);}
    }
    BOOL worldCue=world.cueSerial!=HeardCueSerial&&world.lastCue.length;
    HeardCueSerial=world.cueSerial;
    if(footsteps!=expected)fprintf(stderr,"Cue/stance mismatch at tick %lu: requests %lu contacts %ld, semantic %s\n",
        (unsigned long)AudioTicks,(unsigned long)footsteps,(long)expected,[receipt[@"semantic"]UTF8String]);
    CHECK(expected>=0&&footsteps==(NSUInteger)expected);
    CHECK(other==(worldCue?1:0));
    AudioTicks++;AudioContacts+=(NSUInteger)expected;AudioSteps+=footsteps;OtherCues+=other;
}}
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
    NSArray *departing=ObserveCrewRetirement(world,view);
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
    NoRetainedCrew(world,view,departing);
}
int main(int argc,char **argv) { @autoreleasepool {
    CHECK(argc==2||argc==3);NSString *station=@(argv[1]);BOOL reloadTour=argc==3&&!strcmp(argv[2],"--reload-tour");CHECK(argc==2||reloadTour);
    CHECK([station isEqual:@"drift"]||[station isEqual:@"freeport"]);
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    method_setImplementation(class_getInstanceMethod(DWorld.class,@selector(saveURL)),(IMP)DisposableSave);
    Recorder=[CueRecorder new];Recorder.cues=[NSMutableArray array];
    method_setImplementation(class_getClassMethod(GameAudio.class,@selector(shared)),(IMP)RecordAudio);
    Class modeClass=[EngineRegistry.shared localGameMode:FSGame()];
    CHECK(modeClass&&[NSStringFromClass(modeClass)isEqual:@"DMode"]);
    CGSize size=CGSizeMake(940,680);id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();CHECK(gpu);
    SCNRenderer *metal=[SCNRenderer rendererWithDevice:gpu options:nil];CHECK(metal);
    SceneKitRefresh *refresh=[[SceneKitRefresh alloc]initWithRenderer:metal size:size];[refresh buildLocalWorld];
    id<LocalGameMode> mode=nil;@autoreleasepool {mode=[[modeClass alloc]initWithRefresh:refresh size:size];CHECK(mode.requiresPlayControls);}
    DWorld *world=[(id)mode valueForKey:@"world"];id view=[(id)mode valueForKey:@"renderer"];CHECK(world&&view);
    NSArray *initialDeparting=nil;
    if(![station isEqual:@"drift"]){
        // Supported disposable career migration sets the initial actual dock.
        // No subsequent player/crew positioning is assigned by this witness.
        initialDeparting=ObserveCrewRetirement(world,view);
        @autoreleasepool {
            NSMutableDictionary *state=[world.careerState mutableCopy];[state removeObjectForKey:@"fleetWorld"];
            state[@"lastDock"]=station;state[@"dock"]=station;CHECK([world loadCareer:state]);
        }
    }
    CHECK([world.interior isEqual:station]&&world.activity==DOnFoot&&!world.aboard);Settle(mode,world);
    if(initialDeparting) NoRetainedCrew(world,view,initialDeparting);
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
    CHECK(AudioContacts>0&&AudioContacts==AudioSteps&&OtherCues>0);
    // Optional lifetime stress uses the existing supported same-session
    // career reload/migration path. It is not evidence of physical flight;
    // the original actual board/airlock/disembark route above is unchanged.
    if(reloadTour)for(NSString *sid in @[@"helix",@"cinder",@"sluice",@"drift",station])if(![sid isEqual:world.interior]){@autoreleasepool{
        NSArray *old=ObserveCrewRetirement(world,view);SCNNode *player=PlayerNode(view,world);
        @autoreleasepool {
            NSMutableDictionary *state=[world.careerState mutableCopy];[state removeObjectForKey:@"fleetWorld"];state[@"lastDock"]=sid;state[@"dock"]=sid;
            CHECK([world loadCareer:state]&&[world.interior isEqual:sid]&&world.activity==DOnFoot);
        }
        Settle(mode,world);CHECK(PlayerNode(view,world)==player);
        NoRetainedCrew(world,view,old);
    }}
    printf("PASS ordinary native %s %s actual board/airlock and disembark, same node, no coordinate travel debt; %lu actual player stance contacts = %lu footstep requests across %lu ticks, %lu other world cues preserved (silent event witness)\n",
           station.UTF8String,[DPeople localPackRequested]?"external":"stock",(unsigned long)AudioContacts,(unsigned long)AudioSteps,(unsigned long)AudioTicks,(unsigned long)OtherCues);
    return 0;
}}
