// Actual authored space traffic, no position overrides or fabricated
// traffic path. Also tests the reusable continuous sphere math separately.
#import "../cgame/Driftline.h"
#import "../cgame/DSectorTraffic.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line%d %s\n",__LINE__,#e);exit(1);}}while(0)
@interface TrafficSaveWorld:DWorld @end
@implementation TrafficSaveWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
static void Geometry(void){
    float t=0;simd_float3 n=0,c=0;
    CHECK(DSectorSphereSweep((simd_float3){-100,0,0},(simd_float3){100,0,0},c,50,&t,&n)&&fabsf(t-.25f)<.00001f&&n.x<-.999f);
    CHECK(!DSectorSphereSweep((simd_float3){-100,50,0},(simd_float3){100,50,0},c,50,&t,&n));
    CHECK(!DSectorSphereSweep((simd_float3){-45,0,0},(simd_float3){-60,0,0},c,50,&t,&n));
    CHECK(DSectorSphereSweep((simd_float3){-50,0,0},(simd_float3){-49,0,0},c,50,&t,&n)&&t==0&&n.x<-.999f);
    CHECK(!DSectorSphereSweep((simd_float3){-50,0,0},(simd_float3){-50,8,0},c,50,&t,&n));
    simd_float3 a=DSectorAvoidance((simd_float3){-100,0,0},(simd_float3){40,0,0},36,(simd_float3){100,0,0},(simd_float3){-40,0,0},36,40);
    simd_float3 b=DSectorAvoidance((simd_float3){100,0,0},(simd_float3){-40,0,0},36,(simd_float3){-100,0,0},(simd_float3){40,0,0},36,40);
    CHECK(a.z*b.z<0&&fabsf(a.z)>.1f&&fabsf(b.z)>.1f);
    printf("PASS actual shared sphere sweep head-on, tangent, inward/outward existing contact and reciprocal head-on course separation\n");
}
static BOOL Mobile(DBody *b){return b.traffic&&!b.canister&&(!b.pirate||b.hull>0)&& (b.pirate||b.path.count>=2);}
int main(void){@autoreleasepool{
    [NSApplication sharedApplication];setvbuf(stdout,NULL,_IONBF,0);FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    Geometry();DWorld *w=[[TrafficSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    CHECK(w&&w.activity==DOnFoot&&w.trade.ledger.credits==600);
    NSMutableArray<DBody *> *ships=[NSMutableArray array];
    for(DBody *b in w.bodies)if(Mobile(b)) [ships addObject:b];
    CHECK(ships.count==8);simd_float3 previous[8];float travelled[8]={0};NSInteger index[8];int changes[8]={0};float clearance=INFINITY;
    for(NSUInteger i=0;i<ships.count;i++){previous[i]=ships[i].position;index[i]=ships[i].pathIndex;}
    for(int tick=0;tick<60*240;tick++){
        [w step:1.f/60 input:(DInput){0}];
        for(NSUInteger i=0;i<ships.count;i++){
            DBody *a=ships[i];travelled[i]+=simd_distance(previous[i],a.position);previous[i]=a.position;
            if(index[i]!=a.pathIndex){changes[i]++;index[i]=a.pathIndex;}
            for(NSUInteger j=i+1;j<ships.count;j++){
                DBody *b=ships[j];float gap=simd_distance(a.position,b.position)-a.radius-b.radius;
                clearance=fminf(clearance,gap);
                if(gap<-.025f){fprintf(stderr,"actual mobile overlap %s %s %.4fm at tick%d\n",a.callsign.UTF8String,b.callsign.UTF8String,gap,tick);CHECK(NO);}
            }
        }
    }
    for(NSUInteger i=0;i<ships.count;i++){
        DBody *b=ships[i];printf("actual traffic %s moved%.1fm waypoints%d authoredSpeed%.1f\n",b.callsign.UTF8String,travelled[i],changes[i],b.speed);
        CHECK(travelled[i]>b.speed*240*.90f&&changes[i]>=2);
    }
    printf("PASS 8 actual authored resident sector craft, 240s and %d native pair checks, min physical clearance %.3fm, all routes advance\n",60*240*28,clearance);
    return 0;
}}
