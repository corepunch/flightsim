// Actual native review only; never inject a rider, change an actor agenda,
// teleport a bus, force dwell, override speed or replay a manufactured case.
#import "../cgame/Harbor.h"
#import <Metal/Metal.h>
#define Require(a) NSCAssert((a),@"TransitPassengerReview: %s",#a)
int main(int argc,char **argv){@autoreleasepool {
    if(argc<2||argc>5||!MTLCreateSystemDefaultDevice())return 2;
    NSInteger seconds=500;BOOL schedule=NO,bends=NO,geometryOnly=NO;
    for(int i=2;i<argc;++i){if(!strcmp(argv[i],"--schedule"))schedule=YES;else if(!strcmp(argv[i],"--long"))seconds=1200;
        else if(!strcmp(argv[i],"--bends"))bends=YES;else if(!strcmp(argv[i],"--geometry"))geometryOnly=YES;else return 2;}
    NSError *err=nil;NSURL *url=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    HWorld *world=[[HWorld alloc]initWithDirectory:url content:[@"[]" dataUsingEncoding:NSUTF8StringEncoding] error:&err];Require(world);
    world.transitPassengerPilotEnabled=YES;world.transitSchedulePilotEnabled=schedule;
    if(bends){
        NSArray *original=world.transitConnectorReview;
        world.transitBendConnectorsEnabled=YES;NSArray *fitted=world.transitConnectorReview;Require(original.count==fitted.count);
        NSUInteger central=0,east=0,improved=0;NSMutableSet *eastModels=[NSMutableSet set];
        for(NSUInteger i=0;i<fitted.count;++i){NSDictionary *before=original[i],*after=fitted[i];Require([before[@"vehicle"] isEqual:after[@"vehicle"]]&&[before[@"sign"] isEqual:after[@"sign"]]);
            NSArray *sign=after[@"sign"];float x=[sign[0] floatValue],z=[sign[1] floatValue];
            if([before[@"valid"] boolValue])Require([before isEqual:after]); // every original direct path exact
            else if([after[@"valid"] boolValue])++improved;
            if(fabsf(x+128.445f)<.01f&&(fabsf(z+309)<.01f||fabsf(z+147)<.01f)){Require([before[@"valid"] boolValue]&&[before isEqual:after]);++central;}
            if(fabsf(x-837.445f)<.01f&&(fabsf(z+131)<.01f||fabsf(z+293)<.01f)){
                Require([after[@"valid"] boolValue]&&[after[@"bends"] unsignedIntegerValue]>0&&[after[@"length"] floatValue]<3.2f);++east;[eastModels addObject:after[@"model"]];}
            NSData *bytes=[NSJSONSerialization dataWithJSONObject:after options:NSJSONWritingSortedKeys error:NULL];Require(bytes);
            printf("CONNECTOR %s\n",[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding].UTF8String);
        }
        Require(central==4&&east==4&&eastModels.count==2&&improved>=4);
        printf("PASS native physical connector preflight: %lu exact central and %lu new actual east stop/model paths, %lu total improved; no rider motion claimed\n",(unsigned long)central,(unsigned long)east,(unsigned long)improved);
    }
    if(geometryOnly){
        Require(bends);NSArray *legs=world.transitBoardableLegs;
        NSUInteger wrap=0,longer=0;NSMutableSet *coaches=[NSMutableSet set];
        for(NSDictionary *leg in legs){
            NSUInteger i=[leg[@"fromStop"] unsignedIntegerValue],n=[leg[@"stopCount"] unsignedIntegerValue],to=[leg[@"nextStop"] unsignedIntegerValue];
            Require(n>=2&&to==(i+1)%n&&![leg[@"origin"] isEqual:leg[@"destination"]]);
            wrap+=(to==0);longer+=([leg[@"chord"] floatValue]>280.f);[coaches addObject:leg[@"bus"]];
            printf("LEGAL service %s stop %lu -> %lu/%lu, anchors %ld -> %ld, chord %.1fm\n",[leg[@"bus"] UTF8String],(unsigned long)i,(unsigned long)to,(unsigned long)n,(long)[leg[@"origin"] integerValue],(long)[leg[@"destination"] integerValue],[leg[@"chord"] floatValue]);
        }
        Require(legs.count>4&&coaches.count>=4&&wrap>0&&longer>0);
        printf("PASS physical service topology: %lu supported native coach/stop combinations, %lu circular seam, %lu genuine longer-than-280m, no dwell/route/actor changes\n",(unsigned long)legs.count,(unsigned long)wrap,(unsigned long)longer);
        return 0;
    }
    printf("Schedule opt-in %d, pole bends %d\n",world.transitSchedulePilotEnabled,world.transitBendConnectorsEnabled);
    NSUInteger originalBuses=0;NSMutableDictionary *paths=[NSMutableDictionary dictionary],*flows=[NSMutableDictionary dictionary];
    for(HCar *c in world.cars)if(c.bus){++originalBuses;paths[c.identifier]=c.patrol.route;flows[c.identifier]=c.flow;}
    Require(originalBuses==6);
    HPerson *person=nil;HWalkAgenda *agenda=nil;NSString *identity=nil,*appearance=nil,*vehicle=nil;
    NSInteger seed=0;NSUInteger trips=0;BOOL planned=NO;float distance=0;simd_float2 previous={0};BOOL previousFoot=NO;
    NSUInteger lastPhase=0,previousBoarded=0;
    NSMutableDictionary *signatures=[NSMutableDictionary dictionary];
    for(int tick=0;tick<seconds*30;++tick) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/30 aspect:1.7778f];
        NSUInteger buses=0;
        for(HCar *c in world.cars)if(c.bus){++buses;Require(c.patrol.route==paths[c.identifier]&&[c.flow isEqual:flows[c.identifier]]);}
        Require(buses==originalBuses);
        if(world.transitPilotFault){fprintf(stderr,"FAULT: real pilot failed closed at stage %ld, time %.1fs (not acceptance)\n",(long)world.transitPilotPhase,world.elapsed);return 1;}
        if(world.transitPilotResident) {
            HPerson *actual=nil;for(HPerson *p in world.npcs)if([p.identifier isEqual:world.transitPilotResident]){Require(!actual);actual=p;}
            Require(actual&&actual.agenda&&actual.transitPilot);
            if(!person){person=actual;agenda=actual.agenda;identity=actual.identifier.copy;appearance=actual.appearance.copy;
                seed=agenda.seed;trips=agenda.completedTrips;planned=agenda.plannedTransit;vehicle=world.transitPilotBus.copy;previous=person.position;previousFoot=YES;
                Require([identity hasPrefix:@"resident-"]&&agenda.destination==HWalkTransit);
            }
            Require(person==actual&&agenda==actual.agenda&&agenda.seed==seed&&[identity isEqual:actual.identifier]&&[appearance isEqual:actual.appearance]&&
                agenda.completedTrips==trips&&[vehicle isEqual:world.transitPilotBus]);
            float moved=simd_distance(previous,person.position);
            if(previousFoot&&person.activity==HActivityOnFoot)Require(moved<.09f); // no position snap at door or curb
            else Require(moved<1.1f);
            distance+=moved;previous=person.position;previousFoot=person.activity==HActivityOnFoot;
            if(world.transitBoardedCount>previousBoarded){Require(person.activity==HActivityRiding&&[person.vehicleIdentifier isEqual:vehicle]);
                previousBoarded=world.transitBoardedCount;printf("Real resident %s boarded %s at t=%.1f planned=%d\n",identity.UTF8String,vehicle.UTF8String,world.elapsed,planned);}
            if(lastPhase!=(NSUInteger)world.transitPilotPhase){lastPhase=world.transitPilotPhase;printf("Stage %lu xz %.2f %.2f at %.1f\n",(unsigned long)lastPhase,person.position.x,person.position.y,world.elapsed);fflush(stdout);}
        } else if(person) {
            if(world.transitAlightedCount){Require(person.activity==HActivityOnFoot&&!person.transitPilot&&!person.vehicleIdentifier&&person.agenda==agenda&&agenda.seed==seed);
                Require(simd_distance(previous,person.position)<.09f&&distance>40);
                // Resumes same real network agenda; a failed individual path
                // selection can briefly retry, but must actually walk again.
                BOOL resumed=person.patrol!=nil;
                for(int j=0;j<90&&!resumed;++j){[world tick:(HarborInput){0} dt:1.f/30 aspect:1.7778f];resumed=person.patrol!=nil;}
                Require(resumed);printf("PASS: same resident %s completed actual ride %.1fm, alighted, rejoined real graph; planned=%d\n",identity.UTF8String,distance,planned);if(world.transitSchedulePilotEnabled&&!planned){fprintf(stderr,"Natural ride passed, scheduled preference not yet proven\n");return 3;}return 0;
            }
            // Cancelled pre-door approach: same resident physically returned
            // to its anchor. Another actual waiter may later qualify.
            person=nil;agenda=nil;identity=nil;appearance=nil;vehicle=nil;distance=0;lastPhase=0;
        }
        // A 0.1s native trace captures the brief actual door-open window;
        // print transitions only, plus 15s checkpoints for persistent goals.
        if(tick%3==0){
            NSMutableSet *present=[NSMutableSet set];
            for(NSDictionary *row in world.transitTrace){
                BOOL resident=[row[@"kind"] isEqual:@"resident"];
                NSString *key=resident?row[@"resident"]:[NSString stringWithFormat:@"%@/%@",row[@"vehicle"],row[@"stop"]];
                [present addObject:key];
                NSArray *sig=resident?@[row[@"state"],row[@"plannedVehicle"],row[@"waiting"],row[@"trafficHolding"],row[@"retreat"],row[@"yieldTo"]]:
                    @[row[@"open"],row[@"earlyWindow"],row[@"exactWaiters"],row[@"acceptedWaiters"],row[@"next"]];
                if(![sig isEqual:signatures[key]]||tick%450==0){
                    NSData *bytes=[NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:NULL];
                    Require(bytes);printf("TRACE t=%.3f %s\n",world.elapsed,[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding].UTF8String);signatures[key]=sig;
                }
            }
            for(NSString *key in signatures.allKeys)if(![present containsObject:key]){printf("TRACE t=%.3f ended=%s\n",world.elapsed,key.UTF8String);[signatures removeObjectForKey:key];}
        }
        if(tick%1800==0){NSData *diagnostics=[NSJSONSerialization dataWithJSONObject:world.transitDiagnostics options:0 error:NULL];printf("Diagnostic t=%.0f %s\n",world.elapsed,[[NSString alloc]initWithData:diagnostics encoding:NSUTF8StringEncoding].UTF8String);printf("t=%.0f waits=%lu geometryReject=%lu timeReject=%lu boarded=%lu alighted=%lu\n",world.elapsed,(unsigned long)world.transitMatchedWaits,(unsigned long)world.transitRejectedGeometry,(unsigned long)world.transitRejectedTime,(unsigned long)world.transitBoardedCount,(unsigned long)world.transitAlightedCount);fflush(stdout);}
    }
    NSData *diagnostics=[NSJSONSerialization dataWithJSONObject:world.transitDiagnostics options:0 error:NULL];printf("Final diagnostic %s\n",[[NSString alloc]initWithData:diagnostics encoding:NSUTF8StringEncoding].UTF8String);fflush(stdout);
    fprintf(stderr,"UNAVAILABLE: no complete natural resident+scheduled bus+later-stop ride in %ld simulated seconds (matches=%lu geometry=%lu time=%lu boarded=%lu alighted=%lu)\n",(long)seconds,(unsigned long)world.transitMatchedWaits,(unsigned long)world.transitRejectedGeometry,(unsigned long)world.transitRejectedTime,(unsigned long)world.transitBoardedCount,(unsigned long)world.transitAlightedCount);return 2;
}}
