// Native ordinary movement from a fixed public ingress node. Only the
// test observer's initial position is chosen; every subsequent player step,
// resident, traffic body, and camera frame comes from the real game.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
static void Frame(SCNRenderer *r,HRenderer*v,HWorld*w,NSURL*out,int frame,CGSize size){
    NSImage *img=[r snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *rep=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];
    NSData *jpg=[rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.74}];
    NSString *name=[NSString stringWithFormat:@"frame-%05d.jpg",frame];
    HCheck([jpg writeToURL:[out URLByAppendingPathComponent:name] atomically:YES]);
}
static BOOL ClearPoint(HWorld*w,simd_float2 p){
    NSNumber *g=[w.city groundSurfaceAt:p];if(!g||[w.city blocks:p radius:.38f altitude:g.floatValue travelHeight:nil])return NO;
    for(HCar*c in w.cars)if([c bodyDistanceTo:p]<.44f)return NO;
    return YES;
}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc>=4);FSSetGame(@"HarborDistrict");const CGSize size={960,540};
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*spec=[NSURL fileURLWithPath:@(argv[2])],*out=[NSURL fileURLWithPath:@(argv[3]) isDirectory:YES];
    NSArray *rows=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:spec] options:0 error:nil];HCheck(rows.count);
    NSFileManager *fm=NSFileManager.defaultManager;HCheck([fm createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil]);
    NSUInteger failed=0,visited=0;
    for(NSDictionary*q in rows)@autoreleasepool{
        NSString *label=q[@"label"],*name=q[@"labelID"];if(argc>4&&![name isEqual:@(argv[4])])continue;
        NSArray *raw=q[@"route"];HCheck(raw.count>=2);
        NSMutableData *points=[NSMutableData dataWithLength:raw.count*sizeof(simd_float2)];simd_float2 *path=points.mutableBytes;
        for(NSUInteger i=0;i<raw.count;++i)HCheck(HPoint(raw[i],&path[i]));
        SCNScene*scene=SCNScene.scene;SCNNode*cam=SCNNode.node;[scene.rootNode addChildNode:cam];
        WorldScene*gallery=[[WorldScene alloc]initWithParent:scene.rootNode];
        __attribute__((objc_precise_lifetime)) HSession*session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:gallery];
        HWorld*w=[session valueForKey:@"game"];HRenderer*v=[session valueForKey:@"renderer"];HCheck(w&&v&&w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled);
        if(!ClearPoint(w,path[0])){printf("ROUTE UNAVAILABLE %s original public ingress obstructed %.2f %.2f\n",name.UTF8String,path[0].x,path[0].y);failed++;continue;}
        [w.player enter:HActivityOnFoot vehicle:nil at:path[0]];w.player.yaw=w.cameraYaw=HBearing(path[1]-path[0]);
        w.checkpointingEnabled=NO;
        SCNRenderer*r=nil;NSURL *clip=[out URLByAppendingPathComponent:name isDirectory:YES];
        BOOL video=!!getenv("HARBOR_RECORD")&&([name isEqual:@"beverly-ridge"]||[name isEqual:@"ocean-downtown"]||[name isEqual:@"mill-courts"]||[name isEqual:@"dock-head"]);
        if(video){HCheck([fm createDirectoryAtURL:clip withIntermediateDirectories:YES attributes:nil error:nil]);r=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];r.scene=scene;r.pointOfView=cam;HCheck(r.device);}
        NSMutableSet *walkers=[NSMutableSet set],*moving=[NSMutableSet set],*driverIDs=[NSMutableSet set],*typed=[NSMutableSet set],*realArrivals=[NSMutableSet set],*departures=[NSMutableSet set];
        NSMutableDictionary *dwell=[NSMutableDictionary dictionary];
        NSUInteger next=1,frames=0,samples=0,p50sum=0,p50moving=0,carSum=0,staticSum=0,dynamicSum=0,siteSum=0,max50=0;
        BOOL reached=NO;float total=0,maxStep=0;simd_float2 prior=w.player.position;float best=INFINITY,stagnant=0;
        printf("ROUTE START %s target %.3f,%.3f ingress %.3f,%.3f path %.2fm\n",name.UTF8String,path[raw.count-1].x,path[raw.count-1].y,prior.x,prior.y,[q[@"metres"] floatValue]);fflush(stdout);
        for(int tick=0;tick<60*200;++tick)@autoreleasepool{
            simd_float2 here=w.player.position;
            while(next+1<raw.count&&simd_distance(here,path[next])<.39f){next++;best=INFINITY;stagnant=0;}
            float distance=simd_distance(here,path[next]);
            if(next+1==raw.count&&distance<.55f){reached=YES;break;}
            if(distance+.025f<best){best=distance;stagnant=0;}else stagnant+=1.f/60;
            simd_float2 desired=(path[next]-here)/fmaxf(distance,.001f);
            float delta=HClamp(HShortAngle(HBearing(desired)-w.cameraYaw),-.040f,.040f);
            simd_float2 f=HForward(w.cameraYaw+delta),right={-f.y,f.x};float strength=fminf(.33f,fmaxf(.08f,distance*.36f));
            HarborInput input={.move={simd_dot(right,desired)*strength,simd_dot(f,desired)*strength},.lookDelta={delta,0}};
            // No nonphysical player warp or forced NPC displacement.
            [w tick:input dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);
            float step=simd_distance(prior,w.player.position);total+=step;maxStep=fmaxf(maxStep,step);prior=w.player.position;
            HCheck(step<.115f);
            if(tick%60==0){
                NSUInteger near=0,nearMotion=0,cars=0,staticCars=0,dyn=0,sites=0;
                for(HPerson*p in w.npcs)if(p.activity==HActivityOnFoot&&simd_distance(p.position,w.player.position)<50){
                    near++;[walkers addObject:p.identifier];if(p.speed>.18f){nearMotion++;[moving addObject:p.identifier];}
                    if(p.agenda)[typed addObject:p.identifier];
                }
                for(HCar*c in w.cars)if(simd_distance(c.position,w.player.position)<50){
                    cars++;if(!c.flow&&fabsf(c.speed)<.10f)staticCars++;if(c.civilianDriver){dyn++;[driverIDs addObject:c.identifier];}
                    if([c.identifier hasPrefix:@"sitepark-"])sites++;
                    if(c.patrol.journeyDestination&&c.civilianDriver){
                        NSString *owner=c.civilianDriver.identifier;
                        if(c.patrol.dwellUntil>w.elapsed&&fabsf(c.speed)<.4f){if(!dwell[c.identifier]){dwell[c.identifier]=@[owner,c.patrol.journeyDestination];[realArrivals addObject:c.identifier];}}
                        else if(dwell[c.identifier]&&[dwell[c.identifier][0] isEqual:owner]&&[dwell[c.identifier][1] isEqual:c.patrol.journeyOrigin]&&fabsf(c.speed)>.5f){[departures addObject:c.identifier];[dwell removeObjectForKey:c.identifier];}
                    }
                }
                max50=MAX(max50,near);samples++;p50sum+=near;p50moving+=nearMotion;carSum+=cars;staticSum+=staticCars;dynamicSum+=dyn;siteSum+=sites;
                if(tick%600==0)printf("ROUTE SAMPLE %s %.0fs %.1f,%.1f route %lu/%lu local walkers%lu moving%lu typedUnique%lu cars%lu driven%lu static%lu added%lu\n",name.UTF8String,w.elapsed,w.player.position.x,w.player.position.y,(unsigned long)next,(unsigned long)raw.count,(unsigned long)near,(unsigned long)nearMotion,(unsigned long)typed.count,(unsigned long)cars,(unsigned long)dyn,(unsigned long)staticCars,(unsigned long)sites);
            }
            if(video&&total>[q[@"metres"] floatValue]*.72f&&frames<135){
                [v updateWorld:w dt:1.f/60 viewport:size];[SCNTransaction flush];
                if(tick%4==0){Frame(r,v,w,clip,(int)frames,size);frames++;}
            }
            if(stagnant>18){
                printf("ACTUAL BLOCK %s elapsed%.2f target %.3f,%.3f current %.3f,%.3f gap%.3f\n",name.UTF8String,w.elapsed,path[next].x,path[next].y,w.player.position.x,w.player.position.y,distance);
                for(HPerson*p in w.npcs)if(p.activity==HActivityOnFoot&&simd_distance(p.position,w.player.position)<3)printf("  nearby native resident %s %.3f,%.3f speed%.3f\n",p.identifier.UTF8String,p.position.x,p.position.y,p.speed);
                for(HCar*c in w.cars)if([c bodyDistanceTo:w.player.position]<1.4)printf("  nearby native vehicle %s %.3f,%.3f speed%.3f\n",c.identifier.UTF8String,c.position.x,c.position.y,c.speed);
                break;
            }
        }
        printf("ROUTE RESULT %s reached=%d actual_metres=%.2f maxStep=%.4f native_time=%.2f near50mean=%.2f moving50mean=%.2f peak50=%lu distinctWalkers=%lu distinctMoving=%lu typed=%lu cars50mean=%.2f static50mean=%.2f drivers50mean=%.2f added50mean=%.2f distinctDrivers=%lu witnessedDwells=%lu sameDriverDepartures=%lu frames=%lu\n",name.UTF8String,reached,total,maxStep,w.elapsed,(double)p50sum/MAX(1,samples),(double)p50moving/MAX(1,samples),(unsigned long)max50,(unsigned long)walkers.count,(unsigned long)moving.count,(unsigned long)typed.count,(double)carSum/MAX(1,samples),(double)staticSum/MAX(1,samples),(double)dynamicSum/MAX(1,samples),(double)siteSum/MAX(1,samples),(unsigned long)driverIDs.count,(unsigned long)realArrivals.count,(unsigned long)departures.count,(unsigned long)frames);
        fflush(stdout);visited++;if(!reached)failed++;
    }
    HCheck(visited>0);return failed?1:0;
}}