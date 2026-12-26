#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "../cgame/HAction.h"
#import "../cgame/HCharacterVisual.h"
@interface HWalkAgenda (BenchReview)
@property(nonatomic,readonly) NSInteger goal;
@end
@interface HBenchGateLibrary : HCharacterVisualLibrary
@property(nonatomic,strong) dispatch_queue_t gateQueue;
@property(nonatomic) NSUInteger queuedJobs;
@end
@implementation HBenchGateLibrary
- (dispatch_queue_t)benchPreparationQueue {
    ++_queuedJobs;
    return self.gateQueue;
}

@end

static void CheckUnpreparedHeadlessAttachment(HWorld *world,HPerson *person) {
    HCharacterVisualLibrary *characters=[[HCharacterVisualLibrary alloc]initWithError:NULL];
    if (characters.localPackRequested) return;
    HCheck(person.benchProgress && person.agenda.reservedBenchMotion && !person.benchTake);
    SCNScene *scene=[SCNScene scene];
    SCNNode *camera=[SCNNode node];
    WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode device:MTLCreateSystemDefaultDevice()];
    NSArray *previous=scene.rootNode.childNodes;
    HCheck(![[HRenderer alloc]initWithWorld:world scene:scene camera:camera parent:scene.rootNode
                                worldScene:presentation characters:characters]);
    HCheck([previous isEqual:scene.rootNode.childNodes] && !person.benchTake);
}

static uint32_t Word(const uint8_t **p){uint32_t v;memcpy(&v,*p,4);*p+=4;return CFSwapInt32LittleToHost(v);}
static float Float(const uint8_t **p){uint32_t b=Word(p);float f;memcpy(&f,&b,4);return f;}
static simd_float4x4 CameraPose(simd_float3 eye,simd_float3 target){
    simd_float3 z=simd_normalize(eye-target),x=simd_normalize(simd_cross((simd_float3){0,1,0},z)),y=simd_cross(z,x);
    return (simd_float4x4){.columns={{x.x,x.y,x.z,0},{y.x,y.y,y.z,0},{z.x,z.y,z.z,0},{eye.x,eye.y,eye.z,1}}};
}
// The private exact-offset provider has one actual baked/dynamic geometry
// node rather than a legacy SceneKit skeleton hierarchy. Verify the native
// published geometry and its real floor contact, not a fictional Pelvis node.
static float ExternalSole(SCNNode *node){
    NSArray<SCNGeometrySource *> *sources=[node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex];
    HCheck(sources.count==1);SCNGeometrySource *source=sources.firstObject;
    HCheck(source.componentsPerVector==3&&source.bytesPerComponent==sizeof(float));
    const uint8_t *base=source.data.bytes;simd_float4x4 world=node.simdWorldTransform;float minimum=INFINITY;
    for(NSUInteger i=0;i<source.vectorCount;i++){float xyz[3];memcpy(xyz,base+source.dataOffset+i*source.dataStride,sizeof(xyz));
        float y=simd_mul(world,(simd_float4){xyz[0],xyz[1],xyz[2],1}).y;HCheck(isfinite(y));minimum=fminf(minimum,y);}
    return minimum;
}
static NSDictionary *NativeBench(HRenderer *view,HPerson *person,SCNNode **same,NSString **model){
    NSDictionary *receipt=[view characterReceiptForIdentity:person.identifier];
    BOOL external=[receipt[@"provider"]isEqual:@"external"];
    SCNNode *root=[view.scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:person.identifier] recursively:YES];
    HCheck(root&&!root.hidden&&root.childNodes.count==1);
    NSString *actualModel;
    if(external){
        HCheck([receipt[@"visible"]boolValue]&&[receipt[@"worldPose"]length]&&root.childNodes.firstObject.geometry);
        actualModel=receipt[@"model"];
    }else{
        HCheck([receipt[@"provider"]isEqual:@"stock"]&&[receipt[@"tracks"]count]&&[root childNodeWithName:@"Pelvis" recursively:YES]);
        actualModel=[@"stock:" stringByAppendingString:person.appearance];
    }
    HCheck(actualModel.length);
    if(!*same){*same=root.childNodes.firstObject;*model=actualModel;}
    HCheck(*same==root.childNodes.firstObject&&[*model isEqual:actualModel]);
    if(person.benchProgress){HCheck([receipt[@"semantic"]isEqual:@"bench"]&&fabsf([receipt[@"phase"]floatValue]-person.benchProgress.floatValue)<.003f);}
    else HCheck(![receipt[@"semantic"]isEqual:@"bench"]);
    return receipt;
}
static void Capture(HWorld *world,HPerson *person,NSArray *row,NSURL *output,NSString *label,HRenderer **viewp,SCNRenderer **renderp) {
    if(!*viewp){*viewp=HTestRenderer(world);*renderp=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];(*renderp).scene=(*viewp).scene;(*renderp).pointOfView=(*viewp).camera;(*renderp).playing=YES;}
    HRenderer *view=*viewp;SCNRenderer *renderer=*renderp;
    float yaw=[row[5] floatValue],floor=[row[3] floatValue];simd_float3 center={[row[2] floatValue],floor+.80f,[row[4] floatValue]},forward={sinf(yaw),0,cosf(yaw)},right={cosf(yaw),0,-sinf(yaw)};
    simd_float3 eye=center+forward*2.7f+right*2.1f+(simd_float3){0,.32f,0};
    if([world.city cameraScale:center boom:eye-center]<.95f)eye=center+forward*2.7f-right*2.1f+(simd_float3){0,.32f,0};
    simd_float4x4 pose=CameraPose(eye,center);
    CGSize size=CGSizeMake(940,680);[view updateWorld:world dt:1.f/30 viewport:size cameraPose:&pose];[SCNTransaction flush];
    id<MTLDevice> device=renderer.device;id<MTLCommandQueue> queue=[device newCommandQueue];
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:size.width height:size.height mipmapped:NO];desc.usage=MTLTextureUsageRenderTarget;desc.storageMode=MTLStorageModeShared;
    id<MTLTexture> tex=[device newTextureWithDescriptor:desc];MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLCommandBuffer> command=[queue commandBuffer];[renderer renderAtTime:world.elapsed viewport:(CGRect){CGPointZero,size} commandBuffer:command passDescriptor:pass];[command commit];[command waitUntilCompleted];HCheck(command.status==MTLCommandBufferStatusCompleted);
    NSUInteger width=size.width,height=size.height;NSMutableData *pixels=[NSMutableData dataWithLength:width*height*4];[tex getBytes:pixels.mutableBytes bytesPerRow:width*4 fromRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0];
    SCNNode *actor=[view.scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:person.identifier] recursively:YES];HCheck(actor&&!actor.hidden);
    NSDictionary *receipt=[view characterReceiptForIdentity:person.identifier];BOOL external=[receipt[@"provider"]isEqual:@"external"];
    SCNNode *pelvis=[actor childNodeWithName:@"Pelvis" recursively:YES];
    if(!external)HCheck(pelvis);else HCheck(actor.childNodes.count==1&&actor.childNodes.firstObject.geometry&&[receipt[@"semantic"]isEqual:@"bench"]);
    NSString *file=[NSString stringWithFormat:@"%@-%@-%@.png",row[1],person.identifier,label];CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();CGImageRef rgb=CGImageCreate(width,height,8,32,width*4,space,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst,provider,NULL,NO,kCGRenderingIntentDefault);HCheck(rgb);NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithCGImage:rgb];NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];CGImageRelease(rgb);CGColorSpaceRelease(space);CGDataProviderRelease(provider);HCheck(png.length&&[png writeToURL:[output URLByAppendingPathComponent:file] atomically:YES]);
    if(external)printf("CAP %s fixture=%ld id=%s model=%s elapsed=%.3f progress=%.4f nativeSole=%.4f floor=%.4f\n",label.UTF8String,(long)[row[1] integerValue],person.identifier.UTF8String,[receipt[@"model"]UTF8String],world.elapsed,person.benchProgress.floatValue,ExternalSole(actor.childNodes.firstObject),floor);
    else printf("CAP %s fixture=%ld id=%s appearance=%s elapsed=%.3f progress=%.4f nativePelvis=%.4f floor=%.4f\n",label.UTF8String,(long)[row[1] integerValue],person.identifier.UTF8String,person.appearance.UTF8String,world.elapsed,person.benchProgress.floatValue,pelvis.presentationNode.simdWorldPosition.y,floor);
    fflush(stdout);
}
static BOOL Observe(NSArray *row,NSURL *output,int seconds,BOOL native,BOOL render,BOOL block,NSString *hashRefusal,BOOL gated,NSString *gatedIdentity){
    HWorld *world=HTestWorld();world.checkpointingEnabled=NO;id<HCity> city=world.city;NSDictionary *ped=city.pedestrianNetwork;
    NSData *raw=[[[NSData alloc] initWithBase64EncodedString:ped[@"packed"] options:0] decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];const uint8_t *p=raw.bytes+4;uint32_t n=Word(&p);Word(&p);Word(&p);HCheck(n>0&&[row[0] unsignedIntValue]<n);simd_float2 *points=calloc(n,sizeof(*points));for(int i=0;i<n;++i){points[i].x=Float(&p);points[i].y=Float(&p);}
    NSInteger leaf=[row[0] integerValue];simd_float2 goal=points[leaf],stance=goal;float best=INFINITY;for(int i=0;i<n;++i){float d=simd_distance(points[i],goal);if(d<11||d>18||!([city groundSurfaceAt:points[i]])||[city blocks:points[i] radius:.38f altitude:[city surface:points[i] from:nil] travelHeight:nil])continue;if(fabsf(d-14)<best){best=fabsf(d-14);stance=points[i];}}free(points);if(!isfinite(best))return NO;
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];world.cameraYaw=HBearing(goal-stance);
    NSMutableSet *targeters=[NSMutableSet new],*arrivals=[NSMutableSet new];NSString *identity=nil;HPerson *tracked=nil;NSUInteger completed=0;float last=0,start=-1,idle=-1,rise=-1,returned=-1,distMax=0;simd_float2 previous={0,0};BOOL hasPrevious=NO;
    HRenderer *view=nil;SCNRenderer *renderer=nil;BOOL captured[3]={};float maxGap=0;NSString *blockedID=nil;float blockAt=-1;
    HBenchGateLibrary *gate=nil;
    id<HBenchPreparation> withheld=nil;
    NSUInteger standingTicks=0;
    BOOL released=NO;
    if (gated) {
        view=HTestRenderer(world);
        renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
        gate=[[HBenchGateLibrary alloc]initWithError:NULL];
        HCheck(gate && !gate.localPackRequested);
        gate.gateQueue=dispatch_queue_create("HarborDistrict.bench.review",DISPATCH_QUEUE_SERIAL);
        dispatch_suspend(gate.gateQueue);
        __weak id<HBenchPreparation> abandoned=nil;
        @autoreleasepool {
            id<HBenchPreparation> first=[gate prepareBenchTakeForAppearance:@"street"];
            abandoned=first;
            HCheck(first && gate.queuedJobs==1);
        }
        HCheck(!abandoned);
        @autoreleasepool {
            id<HBenchPreparation> replacement=[gate prepareBenchTakeForAppearance:@"street"];
            HCheck(replacement && gate.queuedJobs==1 && ![replacement pollMotion:NULL take:NULL]);
        }

        world.prepareBenchTake=^id<HBenchPreparation>(NSString *appearance) {
            id<HBenchPreparation> ticket=[gate prepareBenchTakeForAppearance:appearance];
            HCheck(ticket && ticket==[gate prepareBenchTakeForAppearance:appearance]);
            return ticket;
        };
    }
    SCNNode *same=nil;NSString *model=nil;NSUInteger nativeBenchTicks=0;float lowest=INFINITY;
    for(int f=0;f<seconds*30;++f) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
        if (gated && released && withheld && ![withheld pollMotion:NULL take:NULL])
            [NSThread sleepForTimeInterval:.005];
        for(HPerson *person in world.npcs){if(person.activity!=HActivityOnFoot||!person.agenda||person.agenda.destination!=HWalkPark||person.agenda.goal!=leaf)continue;
            if (gatedIdentity && ![person.identifier isEqual:gatedIdentity]) continue;
            [targeters addObject:person.identifier];
            if (gated && !released && person.agenda.dwellUntil>world.elapsed+9 &&
                simd_distance(person.position,goal)<.04f) {
                withheld=[gate prepareBenchTakeForAppearance:person.appearance];
                HCheck(withheld && ![withheld pollMotion:NULL take:NULL] && !person.benchProgress && !person.benchTake);
                if (++standingTicks==6) {
                    dispatch_resume(gate.gateQueue);
                    released=YES;
                }
            }
            if(person.agenda.dwellUntil>world.elapsed+.05f&&simd_distance(person.position,goal)<.04f){[arrivals addObject:person.identifier];
                // Separate controlled negative case: place *only the player*
                // in the actual seat approach after a natural resident arrived.
                if(hashRefusal&&[person.identifier isEqual:hashRefusal]&&!blockedID){blockedID=person.identifier;blockAt=world.elapsed;HCheck(!HBenchMotionForAppearance(person.appearance));}
                if(block&&!blockedID){blockedID=person.identifier;blockAt=world.elapsed;float yaw=[row[5] floatValue];simd_float2 front={[row[2] floatValue]+.68f*sinf(yaw),[row[4] floatValue]+.68f*cosf(yaw)};[world.player enter:HActivityOnFoot vehicle:nil at:front];}}
            // The negative body-hash test never relocates or invents a resident.
            // Observe the exact same genuine visitor for at least five seconds.
            if(hashRefusal){
                if([person.identifier isEqual:blockedID]){
                    HCheck(!person.benchProgress&&!HBenchMotionForAppearance(person.appearance));
                    if(world.elapsed>blockAt+5){
                        HCheck(simd_distance(person.position,goal)<.04f&&person.speed<.05f);
                        printf("HASH PASS natural visitor %s (%s) remained ordinary at the same leaf; actual body package failed its pinned hash.\n",blockedID.UTF8String,person.appearance.UTF8String);
                        return YES;
                    }
                }
                continue;
            }
            if(block&&[person.identifier isEqual:blockedID]){HCheck(!person.benchProgress);if(world.elapsed>blockAt+5){HCheck(simd_distance(person.position,goal)<.04f&&person.speed<.05f);printf("BLOCK PASS natural visitor %s remained ordinary at the same leaf, real player blocked physical bench approach.\n",blockedID.UTF8String);return YES;}}
            if(!identity&&person.benchProgress){identity=person.identifier;tracked=person;start=world.elapsed;completed=person.agenda.completedTrips;HCheck([arrivals containsObject:identity]);
              if(gated)HCheck(released&&person.benchTake&&[withheld pollMotion:NULL take:NULL]);
              if(native&&!view){CheckUnpreparedHeadlessAttachment(world,person);view=HTestRenderer(world);renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;}}
            if(![person.identifier isEqual:identity])continue;HCheck(person==tracked&&person.agenda.completedTrips==completed);
            if(hasPrevious)distMax=fmaxf(distMax,simd_distance(previous,person.position));previous=person.position;hasPrevious=YES;
            if(person.benchProgress){HCheck(person.benchFixture.unsignedIntegerValue==[row[1] unsignedIntegerValue]&&person.benchFloor);float t=person.benchProgress.floatValue;
                if(native&&view){float yaw=[row[5] floatValue],floor=[row[3] floatValue];simd_float3 center={[row[2] floatValue],floor+.80f,[row[4] floatValue]},forward={sinf(yaw),0,cosf(yaw)},right={cosf(yaw),0,-sinf(yaw)};simd_float3 eye=center+forward*2.7f+right*2.1f+(simd_float3){0,.32f,0};if([world.city cameraScale:center boom:eye-center]<.95f)eye=center+forward*2.7f-right*2.1f+(simd_float3){0,.32f,0};simd_float4x4 pose=CameraPose(eye,center);[view updateWorld:world dt:1.f/30 viewport:CGSizeMake(940,680) cameraPose:&pose];[renderer updateAtTime:world.elapsed];
                    NSDictionary *receipt=NativeBench(view,person,&same,&model);++nativeBenchTicks;
                    if([receipt[@"provider"]isEqual:@"external"])lowest=fminf(lowest,ExternalSole(same)-floor);
                }
                if(t>=.40f&&t<=.60f&&idle<0)idle=world.elapsed;if(t>.61f&&idle>=0&&rise<0)rise=world.elapsed;
                HCheck(t>=0&&t<=1);last=t;float near=INFINITY;for(HPerson *other in world.npcs)if(other!=person&&other.activity==HActivityOnFoot)near=fminf(near,simd_distance(person.position,other.position));maxGap=fmaxf(maxGap,near<.64f?.64f-near:0);
                if(render&&t>.15f&&t<.30f&&!captured[0]){Capture(world,person,row,output,@"lowering",&view,&renderer);captured[0]=YES;}
                if(render&&t>.43f&&t<.58f&&!captured[1]){Capture(world,person,row,output,@"seated",&view,&renderer);captured[1]=YES;}
                if(render&&t>.83f&&t<.94f&&!captured[2]){Capture(world,person,row,output,@"rising",&view,&renderer);captured[2]=YES;}
            }else if(rise>=0&&last>.9f&&simd_distance(person.position,goal)<.04f){
                if(native){simd_float4x4 pose=view.camera.simdTransform;[view updateWorld:world dt:1.f/30 viewport:CGSizeMake(940,680) cameraPose:&pose];NSDictionary *receipt=NativeBench(view,person,&same,&model);HCheck(nativeBenchTicks>60);
                    BOOL external=[receipt[@"provider"]isEqual:@"external"];if(external)HCheck(lowest>-.022f);
                    printf("PASS: actual %s bench visitor %s model %s, %lu native action ticks, same model/node returned to ordinary action.\n",[receipt[@"provider"]UTF8String],person.identifier.UTF8String,model.UTF8String,(unsigned long)nativeBenchTicks);
                    if(external)printf("Exact external lowest sole relative %.4fm.\n",lowest);}
                returned=world.elapsed;break;}
        }
        if(returned>=0)break;
    }
    if (gated && !released) dispatch_resume(gate.gateQueue);
    if (gated && returned>=0) {
        HCheck(standingTicks==6 && nativeBenchTicks>60);
        printf("PASS: actual bench agenda ticked with the import queue gated for %lu standing ticks.\n",(unsigned long)standingTicks);
    }
    printf("BENCH fixture=%ld leaf=%ld targeters=%lu arrivals=%lu identity=%s start=%.3f idle=%.3f rise=%.3f return=%.3f maxstep=%.4f overlap=%.4f\n",(long)[row[1] integerValue],(long)leaf,(unsigned long)targeters.count,(unsigned long)arrivals.count,identity.UTF8String?:"none",start,idle,rise,returned,distMax,maxGap);fflush(stdout);
    if(returned>=0){HCheck(distMax<.14f&&maxGap<.012f&&idle>start&&rise>idle&&returned>rise&&(!render||(captured[0]&&captured[1]&&captured[2])));return YES;}return NO;
}
int main(int argc,const char *argv[]){@autoreleasepool {
    HCheck(argc>=2);NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    HWorld *world=HTestWorld();NSDictionary *ped=world.city.pedestrianNetwork;NSArray *rows=ped[@"benchSeating"][@"anchors"];HCheck(rows.count);int seconds=argc>2?atoi(argv[2]):180;BOOL render=argc>3&&strcmp(argv[3],"--render")==0;BOOL gated=argc>3&&strcmp(argv[3],"--gated-native")==0;BOOL native=render||gated||(argc>3&&strcmp(argv[3],"--native")==0);BOOL block=argc>3&&strcmp(argv[3],"--block")==0;NSInteger selected=argc>4?atoi(argv[4]):-1;NSString *hashRefusal=argc>5&&strcmp(argv[3],"--hash-refusal")==0?@(argv[5]):nil;NSString *gatedIdentity=gated&&argc>5?@(argv[5]):nil;
    NSUInteger passed=0;for(NSArray *row in rows)@autoreleasepool{if(selected>=0&&[row[1] integerValue]!=selected)continue;if(Observe(row,output,seconds,native,render,block,hashRefusal,gated,gatedIdentity)){++passed;if(native)break;}}
    printf("Bench witness %s=%lu\n",hashRefusal?"controlled hash refusal":block?"controlled approach refusal":"completed natural full cycles",(unsigned long)passed);return passed>0?0:3;
}}
