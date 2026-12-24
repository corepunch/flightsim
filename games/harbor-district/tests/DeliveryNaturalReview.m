#import "Checks.h"
#import <Metal/Metal.h>
#import "../cgame/HDelivery.h"
@interface HDeliveryService (ReadOnlyFreightWitness)
- (NSDictionary *)reviewStateIn:(id<HCity>)city traffic:(NSArray<HCar *> *)cars people:(NSArray<HPerson *> *)people player:(HPerson *)player;
@end
#define Check(x) NSCAssert((x),@"DeliveryNaturalReview: %s",#x)
// Read-only observation of the normal crowd/fleet. The observer
// moves only the player to an existing public footway, never a service
// role, an actor, a trip, a gate, or a route's start index or speed.
// Vehicle presentation only: original through role and driver already exist.
static void FreightFrame(HWorld *w,HCar *van,NSString *name,NSURL *dir,HRenderer **vr,SCNRenderer **rr) {
    if(!dir||!van)return;simd_float2 front=HForward(van.yaw),right={-front.y,front.x};simd_float2 center=van.position;
    float base=[w.city surface:center from:van.travelHeight];simd_float3 aim={center.x,base+1.15f,center.y},eye={0};BOOL found=NO;
    const float signs[]={.74f,-.74f,1.3f,-1.3f,2.1f,-2.1f,2.65f,-2.65f,.2f,-.2f};const float distances[]={8.f,10.5f,14.f};
    for(int k=0;k<3&&!found;k++)for(int i=0;i<10&&!found;i++){
        simd_float2 q=center+(front*cosf(signs[i])+right*sinf(signs[i]))*distances[k];NSNumber *y=[w.city groundSurfaceAt:q];
        if(!y||fabsf(y.floatValue-base)>1.4f||simd_distance(w.player.position,q)<2)continue;
        simd_float3 p={q.x,y.floatValue+2.25f,q.y};BOOL clear=YES;
        for(int j=0;j<=32&&clear;j++){simd_float3 v=simd_mix(p,aim,j/32.f);NSNumber *g=[w.city groundSurfaceAt:v.xz];
            if(!g||[w.city blocks:v.xz radius:.14f altitude:v.y travelHeight:g]||simd_distance(v.xz,w.player.position)<.6f)clear=NO;
            for(HCar *other in w.cars)if(other!=van&&[other bodyDistanceTo:v.xz]<.18f&&fabsf([w.city surface:other.position from:other.travelHeight]-base)<2){clear=NO;break;}
            for(HPerson *person in w.npcs)if(person.activity==HActivityOnFoot&&simd_distance(v.xz,person.position)<.5f){clear=NO;break;}
        }if(clear){eye=p;found=YES;}
    }if(!found){printf("No clear street camera for real freight %s.\n",name.UTF8String);return;}
    HRenderer *view=*vr;SCNRenderer *renderer=*rr;
    if(!view){view=HTestRenderer(w);renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];Check(view&&renderer);renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;*vr=view;*rr=renderer;}
    SCNNode *orientation=SCNNode.node;orientation.simdPosition=eye;[orientation simdLookAt:aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    simd_float4x4 pose=orientation.simdTransform;CGSize size=CGSizeMake(960,540);[view updateWorld:w dt:1.f/30 viewport:size cameraPose:&pose];
    [SCNTransaction flush];NSImage *im=[renderer snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:im.TIFFRepresentation];NSData *jpg=[bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.78}];
    NSString *filename=[NSString stringWithFormat:@"%@-%@-%.1fs.jpg",name,van.identifier,w.elapsed];Check(jpg&&[jpg writeToURL:[dir URLByAppendingPathComponent:filename] atomically:YES]);
}

int main(int argc,char **argv){@autoreleasepool {
    if(argc!=2||!MTLCreateSystemDefaultDevice())return 2;
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSError *error=nil;
    HWorld *world=[[HWorld alloc]initWithDirectory:map content:nil error:&error];Check(world&&world.ambientPopulationEnabled);world.checkpointingEnabled=NO;
    simd_float2 stance=(simd_float2){-42.701f,916.5f};
    Check(![world.city blocks:stance radius:.38f altitude:[world.city surface:stance from:nil] travelHeight:nil]);
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];
    NSDictionary *r=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"routes.json"]] options:0 error:NULL][@"yardService"];Check(r);
    NSInteger source=[r[@"sourceFlow"] integerValue],begin=[r[@"sourceBegin"] integerValue],rejoin=[r[@"sourceRejoin"] integerValue];
    NSArray<NSNumber *> *checks=r[@"checkpoints"];simd_float2 apron;Check(HPoint(r[@"points"][[checks[3] unsignedIntegerValue]],&apron));
    NSMutableSet *roles=[NSMutableSet set],*sourceRoles=[NSMutableSet set];HCar *owner=nil;HVehicleOccupant *driver=nil;NSUInteger count=0;
    float dwell=0,stopped=0,nearest=INFINITY,stepMax=0;HRenderer *view=nil;SCNRenderer *renderer=nil;BOOL shotDwell=NO,shotLeave=NO;NSString *folder=NSProcessInfo.processInfo.environment[@"HARBOR_FREIGHT_EVIDENCE"];NSURL *shots=folder?[NSURL fileURLWithPath:folder isDirectory:YES]:nil;
    if(shots)Check([NSFileManager.defaultManager createDirectoryAtURL:shots withIntermediateDirectories:YES attributes:nil error:NULL]);simd_float2 previous={0};BOOL hadPrevious=NO;
    for(int tick=0;tick<30*600;tick++)@autoreleasepool{
        [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
        for(HCar *car in world.cars){
            if(car.industrialDelivery){[roles addObject:car.identifier];if(car.flow.integerValue==source&&car.flow){[sourceRoles addObject:car.identifier];if(car.patrol.next>=begin-15&&car.patrol.next<=begin+15)++count;}}
            if(car.patrol.serviceSourceFlow){Check(car.civilianDriver&&car.industrialDelivery&&[car.model.identifier isEqual:r[@"model"]]);if(!owner){owner=car;driver=car.civilianDriver;FreightFrame(world,owner,@"enter",shots,&view,&renderer);printf("NATURAL acquired %s existing role at %.2fs; source %ld\n",car.identifier.UTF8String,world.elapsed,(long)source);}Check(owner==car&&car.civilianDriver==driver);}
        }
        if(owner){
            Check([world.cars containsObject:owner]&&owner.civilianDriver==driver&&!owner.damage);
            if(hadPrevious){float step=simd_distance(previous,owner.position);stepMax=fmaxf(stepMax,step);Check(step<.85f);}
            previous=owner.position;hadPrevious=YES;simd_float2 rear=owner.position-HForward(owner.yaw)*owner.model.rearOffset;
            float dist=simd_distance(rear,apron);nearest=fminf(nearest,dist);
            if(dist<.25f&&fabsf(owner.speed)<.13f){stopped+=1.f/30;dwell=fmaxf(dwell,stopped);}else stopped=0;
            if(!shotDwell&&stopped>2){FreightFrame(world,owner,@"actual-apron-work",shots,&view,&renderer);shotDwell=YES;}
            if(!shotLeave&&shotDwell&&dist>7&&fabsf(owner.speed)>.12f){FreightFrame(world,owner,@"leaving",shots,&view,&renderer);shotLeave=YES;}
            if(!owner.patrol.serviceSourceFlow){Check(owner.flow&&owner.flow.integerValue==source&&owner.patrol.next>=rejoin+1&&fabsf(owner.speed)>.1f&&dwell>=9.9f);
                FreightFrame(world,owner,@"moving-on-original-public-flow",shots,&view,&renderer);printf("PASS physical natural visit: %s same original driver, %.2fs stopped at actual apron, moved to public flow %ld index %ld at %.2fs; max step %.3f.\n",owner.identifier.UTF8String,dwell,(long)source,(long)owner.patrol.next,world.elapsed,stepMax);return 0;}
        }
        if(owner&&tick%(30*15)==0){
            HDeliveryService *svc=[world valueForKey:@"delivery"];NSDictionary *diag=[svc reviewStateIn:world.city traffic:world.cars people:world.npcs player:world.player];
            NSData *json=[NSJSONSerialization dataWithJSONObject:diag options:NSJSONWritingSortedKeys error:NULL];Check(json);printf("FREIGHT BLOCKERS %.2fs %s\n",world.elapsed,[[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding].UTF8String);fflush(stdout);
        }
        if(tick%(30*60)==0){printf("NATURAL %.0fs roles %lu original-source roles %lu source-window samples %lu owner %s apron min %.3f dwell %.2f\n",world.elapsed,(unsigned long)roles.count,(unsigned long)sourceRoles.count,(unsigned long)count,owner?owner.identifier.UTF8String:"none",nearest,dwell);fflush(stdout);}
    }
    fprintf(stderr,"OPEN: no completed normal private-yard service; actual eligible %lu source %lu approach samples %lu acquired %s dwell %.2fs apron min %.3f.\n",(unsigned long)roles.count,(unsigned long)sourceRoles.count,(unsigned long)count,owner?owner.identifier.UTF8String:"none",dwell,nearest);return 2;
}}
