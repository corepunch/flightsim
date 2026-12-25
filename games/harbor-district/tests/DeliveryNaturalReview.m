#import "Checks.h"
#import <Metal/Metal.h>
#import <objc/runtime.h>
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


// Passive actual source acquisition call trace; original method is
// invoked exactly once with the live car/path/time. No new role, route,
// actor, pose, speed, traffic signal or delivery call is synthesized.
static BOOL (*OriginalConsider)(id,SEL,HCar*,id<HCity>,HPatrol*,float);
static NSInteger ActualSourceFlow,ActualSourceBegin;static NSUInteger ConsiderCalls,ConsiderGranted;
static NSMutableDictionary<NSString*,NSNumber*> *LastConsiderPrint,*LastActorPrint;
static NSMutableDictionary<NSString*,NSNumber*> *ActualReasons;
static void RearEvidence(HCar *car,id<HCity> city,float *offset,float *lat,float *heading,BOOL *sameGround){
    NSArray *points=[city flowPoints:ActualSourceFlow];simd_float2 a=HVec(points[ActualSourceBegin]),u=simd_normalize(HVec(points[ActualSourceBegin+1])-a);
    simd_float2 rear=car.position-HForward(car.yaw)*car.model.rearOffset;*offset=simd_dot(rear-a,u);*lat=simd_length(rear-a-u*(*offset));*heading=simd_dot(HForward(car.yaw),u);
    NSNumber *g=[city groundSurfaceAt:car.position];*sameGround=g&&(!car.travelHeight||fabsf(g.floatValue-car.travelHeight.floatValue)<.5f);
}
static BOOL ObserveConsider(id service,SEL cmd,HCar *car,id<HCity> city,HPatrol *path,float time){
    float offset,lat,heading;BOOL same;RearEvidence(car,city,&offset,&lat,&heading,&same);
    NSInteger index=car.patrol.next;BOOL passenger=car.civilianPassenger!=nil,driver=car.civilianDriver!=nil,
        damaged=car.damage!=0,bus=car.bus!=nil,journey=car.patrol.journeyDestination!=nil,grade=car.patrol.heights!=nil;
    BOOL result=OriginalConsider(service,cmd,car,city,path,time);ConsiderCalls++;ConsiderGranted+=result;
    NSString *reason=[NSString stringWithFormat:@"exact%d/driver%d/passenger%d/damage%d/bus%d/journey%d/grade%d/reverse%d/rear%d/lat%d/heading%d/ground%d",
        index>=ActualSourceBegin&&index<=ActualSourceBegin+1,driver,passenger,damaged,bus,journey,grade,car.speed<0,fabsf(offset)<=.45f,lat<=.5f,heading>=.995f,same];
    ActualReasons[reason]=@([ActualReasons[reason] unsignedIntegerValue]+1);
    NSNumber *last=LastConsiderPrint[car.identifier];
    if(!last||time-last.floatValue>=15||result){
        LastConsiderPrint[car.identifier]=@(time);
        printf("ACTUAL_CONSIDER t%.3f id=%s index%ld speed%.3f offset%.4f lat%.4f heading%.6f ground%d passenger%d result%d %s\n",time,car.identifier.UTF8String,(long)index,car.speed,offset,lat,heading,same,passenger,result,reason.UTF8String);
    }
    return result;
}
static void InstallConsiderTrace(NSInteger flow,NSInteger begin){
    ActualSourceFlow=flow;ActualSourceBegin=begin;LastConsiderPrint=[NSMutableDictionary dictionary];LastActorPrint=[NSMutableDictionary dictionary];ActualReasons=[NSMutableDictionary dictionary];
    Method m=class_getInstanceMethod(NSClassFromString(@"HDeliveryService"),NSSelectorFromString(@"consider:city:path:time:"));Check(m);
    OriginalConsider=(BOOL(*)(id,SEL,HCar*,id<HCity>,HPatrol*,float))method_getImplementation(m);method_setImplementation(m,(IMP)ObserveConsider);
}
// Read only the same actual vehicle positions and ordinary pedestrian snapshot
// used by HWorld updatePeople. Follow the real same-flow queue by nearest
// centre ahead; never reposition, brake, reserve or admit any participant.
static void LeadQueueEvidence(HWorld *w,HCar *source,NSDictionary *limits,NSDictionary *red,float time){
    NSArray<HCar *> *fleet=w.cars;
    NSUInteger n=fleet.count;HCarObstacle cars[MAX(n,1)];
    int links[MAX(n,1)],walkLinks[1];HTrafficIndex index;
    HTrafficSnapshot snapshot={.cars=cars,.carCount=n,.gradeCity=w.city};
    for(NSUInteger i=0;i<n;++i){HCar *car=fleet[i];cars[i]=(HCarObstacle){car.position,car.model.halfSize,car,car.travelHeight?car.travelHeight.floatValue:NAN};}
    HIndexTraffic(&index,snapshot,links,walkLinks);
    HCar *lead=source;NSMutableSet *seen=[NSMutableSet set];
    for(int depth=0;depth<16&&lead;depth++){
        [seen addObject:lead.identifier];
        simd_float2 front=HForward(lead.yaw),right={-front.y,front.x};
        HCar *next=nil;float nearest=INFINITY;
        for(HCar *c in fleet)if(c!=lead&&[c.flow isEqual:lead.flow]&&![seen containsObject:c.identifier]){
            simd_float2 d=c.position-lead.position;float ahead=simd_dot(d,front),side=fabsf(simd_dot(d,right));
            if(ahead>0&&ahead<25&&ahead<nearest&&side<2&&simd_dot(front,HForward(c.yaw))>.8f){next=c;nearest=ahead;}
        }
        printf("ACTUAL_LEAD_QUEUE t%.3f role=%s depth%d car=%s model=%s flow%ld index%ld center%.3f %.3f speed%.3f yaw%.4f half%.3f %.3f approach%.3f signal%.3f front=%s forward%.3f\n",
            time,source.identifier.UTF8String,depth,lead.identifier.UTF8String,lead.model.identifier.UTF8String,(long)lead.flow.integerValue,(long)lead.patrol.next,lead.position.x,lead.position.y,lead.speed,lead.yaw,lead.model.halfSize.x,lead.model.halfSize.y,limits[lead.identifier]?[limits[lead.identifier] floatValue]:INFINITY,red[lead.identifier]?[red[lead.identifier] floatValue]:INFINITY,next?next.identifier.UTF8String:"none",nearest);
        if(!next||depth>=2)for(HPerson *person in w.npcs)if(person.activity==HActivityOnFoot&&simd_distance(person.position,lead.position)<10){
            HPatrol *path=person.patrol;HWalkAgenda *a=person.agenda;
            simd_float2 proposed=person.position;BOOL hasStep=NO;
            if(path&&path.next>=1&&path.next<(NSInteger)path.route.count){
                simd_float2 delta=HVec(path.route[path.next])-person.position;float l=simd_length(delta);
                if(l>.035f){proposed=person.position+delta*fminf(1,path.speed/30.f/l);hasStep=YES;}
            }
            simd_float2 hazard=0;BOOL denied=hasStep&&HWalkTrafficHazard(&index,snapshot,person.position,proposed,NAN,path.waiting,&hazard);
            NSString *contact=nil;float closest=INFINITY;
            if(denied)for(HCar *c in fleet){float d=simd_distance(c.position,hazard);if(d<closest){closest=d;contact=c.identifier;}}
            printf("ACTUAL_LEAD_FOOT t%.3f car=%s person=%s p%.3f %.3f proposed%.3f %.3f speed%.3f currentGap%.3f nextGap%.3f path%ld/%lu blockedAge%.2f waiting%d gate%d retreat%ld traffic%d hazard%s h%.3f %.3f\n",
                time,lead.identifier.UTF8String,person.identifier.UTF8String,person.position.x,person.position.y,proposed.x,proposed.y,person.speed,[lead bodyDistanceTo:person.position],[lead bodyDistanceTo:proposed],(long)path.next,(unsigned long)path.route.count,[[a valueForKey:@"blockedAge"] floatValue],path.waiting,path.crossing!=nil,(long)[[a valueForKey:@"retreat"] integerValue],denied,contact?contact.UTF8String:"none",hazard.x,hazard.y);
        }
        lead=next;
    }
}
static void SourceRoleEvidence(HWorld *w,HCar *car,float time){
    NSNumber *last=LastActorPrint[car.identifier];if(last&&time-last.floatValue<15)return;LastActorPrint[car.identifier]=@(time);
    float off,lat,heading;BOOL same;RearEvidence(car,w.city,&off,&lat,&heading,&same);
    printf("ACTUAL_SOURCE_ROLE t%.3f id=%s flow%ld index%ld/%ld center%.3f %.3f speed%.3f rearOffset%.4f lat%.4f heading%.6f exact%d passenger%d ground%d\n",time,car.identifier.UTF8String,(long)car.flow.integerValue,(long)car.patrol.next,(long)ActualSourceBegin,car.position.x,car.position.y,car.speed,off,lat,heading,car.patrol.next>=ActualSourceBegin&&car.patrol.next<=ActualSourceBegin+1,car.civilianPassenger!=nil,same);
    NSMutableDictionary *red=[NSMutableDictionary dictionary];for(HCar *c in w.cars)if(c.flow&&c.patrol.next>0&&c.patrol.next<c.patrol.route.count&&w.city.hasSignals)
        red[c.identifier]=[c signalLimitIn:w.city time:w.elapsed];
    NSDictionary *limits=[HCar approachLimits:w.cars signals:red gradeCity:w.city];
    LeadQueueEvidence(w,car,limits,red,time);
    simd_float2 front=HForward(car.yaw),right={-front.y,front.x};
    printf("ACTUAL_SOURCE_LIMIT id=%s approach%.3f signal%.3f",car.identifier.UTF8String,limits[car.identifier]?[limits[car.identifier] floatValue]:INFINITY,red[car.identifier]?[red[car.identifier] floatValue]:INFINITY);
    for(HCar *c in w.cars)if(c!=car&&simd_distance(c.position,car.position)<18){simd_float2 delta=c.position-car.position;
        printf(" %s(flow%ld index%ld FR%.2f/%.2f yaw%.3f speed%.2f)",c.identifier.UTF8String,(long)c.flow.integerValue,(long)c.patrol.next,simd_dot(delta,front),simd_dot(delta,right),c.yaw,c.speed);}
    for(HPerson *person in w.npcs)if(person.activity==HActivityOnFoot&&simd_distance(person.position,car.position)<12){simd_float2 delta=person.position-car.position;printf(" %s(foot %.2f/%.2f v%.2f)",person.identifier.UTF8String,simd_dot(delta,front),simd_dot(delta,right),person.speed);}
    printf("\n");fflush(stdout);
}
static void ConsiderReceipt(void){printf("ACTUAL NATURAL CONSIDER calls%lu granted%lu reasons%s\n",(unsigned long)ConsiderCalls,(unsigned long)ConsiderGranted,ActualReasons.description.UTF8String);}

int main(int argc,char **argv){@autoreleasepool {
    if(argc!=2||!MTLCreateSystemDefaultDevice())return 2;
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSError *error=nil;
    HWorld *world=[[HWorld alloc]initWithDirectory:map content:nil error:&error];Check(world&&world.ambientPopulationEnabled);world.checkpointingEnabled=NO;
    simd_float2 stance=(simd_float2){-42.701f,916.5f};
    Check(![world.city blocks:stance radius:.38f altitude:[world.city surface:stance from:nil] travelHeight:nil]);
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];
    NSDictionary *r=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"routes.json"]] options:0 error:NULL][@"yardService"];Check(r);
    NSInteger source=[r[@"sourceFlow"] integerValue],begin=[r[@"sourceBegin"] integerValue],rejoin=[r[@"sourceRejoin"] integerValue];InstallConsiderTrace(source,begin);
    NSArray<NSNumber *> *checks=r[@"checkpoints"];simd_float2 apron;Check(HPoint(r[@"points"][[checks[3] unsignedIntegerValue]],&apron));
    NSMutableSet *roles=[NSMutableSet set],*sourceRoles=[NSMutableSet set];HCar *owner=nil;HVehicleOccupant *driver=nil;NSUInteger count=0;
    float dwell=0,stopped=0,nearest=INFINITY,stepMax=0;HRenderer *view=nil;SCNRenderer *renderer=nil;BOOL shotDwell=NO,shotLeave=NO;NSString *folder=NSProcessInfo.processInfo.environment[@"HARBOR_FREIGHT_EVIDENCE"];NSURL *shots=folder?[NSURL fileURLWithPath:folder isDirectory:YES]:nil;
    if(shots)Check([NSFileManager.defaultManager createDirectoryAtURL:shots withIntermediateDirectories:YES attributes:nil error:NULL]);simd_float2 previous={0};BOOL hadPrevious=NO;
    for(int tick=0;tick<30*600;tick++)@autoreleasepool{
        [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
        for(HCar *car in world.cars){
            if(car.industrialDelivery){[roles addObject:car.identifier];if(car.flow.integerValue==source&&car.flow){[sourceRoles addObject:car.identifier];if(car.patrol.next>=begin-15&&car.patrol.next<=begin+15){++count;SourceRoleEvidence(world,car,world.elapsed);}}}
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
                FreightFrame(world,owner,@"moving-on-original-public-flow",shots,&view,&renderer);printf("PASS physical natural visit: %s same original driver, %.2fs stopped at actual apron, moved to public flow %ld index %ld at %.2fs; max step %.3f.\n",owner.identifier.UTF8String,dwell,(long)source,(long)owner.patrol.next,world.elapsed,stepMax);ConsiderReceipt();return 0;}
        }
        // Physical observation only: the production priority evaluator uses
        // copied routes. No progress, signal, gear, steering or clocks changed.
        if(owner&&owner.patrol.serviceReturning&&tick%(30*30)==0) {
            NSMutableDictionary *red=[NSMutableDictionary dictionary];
            for(HCar *c in world.cars)if(c.flow&&c.patrol.next>0&&c.patrol.next<c.patrol.route.count&&world.city.hasSignals)
                red[c.identifier]=[c signalLimitIn:world.city time:world.elapsed];
            NSDictionary *limits=[HCar approachLimits:world.cars signals:red gradeCity:world.city];
            simd_float2 front=HForward(owner.yaw),right={-front.y,front.x};
            printf("SERVICE TRACK t%.1f next%ld/last%lu m/s%.3f x%.2f z%.2f yaw%.3f approach%.2f signal%.2f;",world.elapsed,(long)owner.patrol.next,(unsigned long)owner.patrol.route.count-1,owner.speed,owner.position.x,owner.position.y,owner.yaw,limits[owner.identifier]?[limits[owner.identifier] floatValue]:INFINITY,red[owner.identifier]?[red[owner.identifier] floatValue]:INFINITY);
            for(HCar *c in world.cars)if(c!=owner&&simd_distance(c.position,owner.position)<18){simd_float2 delta=c.position-owner.position;printf(" %s(flow%ld distanceFR %.2f/%.2f yaw%.3f v%.2f)",c.identifier.UTF8String,(long)c.flow.integerValue,simd_dot(delta,front),simd_dot(delta,right),c.yaw,c.speed);}
            for(HPerson *person in world.npcs)if(person.activity==HActivityOnFoot&&simd_distance(person.position,owner.position)<12){simd_float2 delta=person.position-owner.position;printf(" %s(foot %.2f/%.2f v%.2f)",person.identifier.UTF8String,simd_dot(delta,front),simd_dot(delta,right),person.speed);}
            printf("\n");fflush(stdout);
        }
        if(tick%(30*60)==0){printf("NATURAL %.0fs roles %lu original-source roles %lu source-window samples %lu owner %s apron min %.3f dwell %.2f\n",world.elapsed,(unsigned long)roles.count,(unsigned long)sourceRoles.count,(unsigned long)count,owner?owner.identifier.UTF8String:"none",nearest,dwell);fflush(stdout);}
    }
    ConsiderReceipt();
    fprintf(stderr,"OPEN: no completed normal private-yard service; actual eligible %lu source %lu approach samples %lu acquired %s dwell %.2fs apron min %.3f.\n",(unsigned long)roles.count,(unsigned long)sourceRoles.count,(unsigned long)count,owner?owner.identifier.UTF8String:"none",dwell,nearest);return 2;
}}
