#import "Checks.h"
#import "Shared.h"
#import <Metal/Metal.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <objc/runtime.h>
#import <stdatomic.h>

// Actual normal Harbor host and renderer, camera placed at a legal street eye.
// A matched baseline/candidate uses the exact same eye, target and lens.
typedef struct { const char *name; simd_float2 eye; simd_float3 target; float field; } LandmarkShot;
static const LandmarkShot views[]={
    {"01-cathedral-from-park",{315,44},{356.5f,23,82},72},
    {"02-cathedral-square",{365,30},{356.5f,20,74},73},
    {"03-fortune-crown-avenue",{300,-318},{341,58,-201},62},
    {"04-fortune-crown-street",{341,-260},{341,55,-201},78},
    {"05-hotel-street",{-55,128},{-54,18,91},70},
    {"06-hotel-corner",{-115,135},{-54,20,91},62}
};
// Candidate street eyes sit on actual cooked ordinary pedestrian routes.
// A pre-survey checks sightlines to each new landmark massing against the
// physical BLD2 volumes; normal-world clearance is rechecked at runtime.
typedef struct { const char *name; simd_float2 eyes[4]; simd_float3 target; float field; } LandmarkItineraryShot;
static const LandmarkItineraryShot itinerary[]={
    {"08-civic-offices",{{-268.415f,-11.000f},{-254.100f,3.545f},{-275.673f,-11.000f},{-261.157f,-11.000f}},{-303.000f,24.780f,35.500f},65},
    {"09-covered-market",{{-235.871f,-113.889f},{-226.588f,-112.000f},{-219.429f,-112.000f},{-253.194f,-125.578f}},{-225.890f,9.160f,-148.500f},60},
    {"10-palace-theatre-house",{{-366.333f,-135.871f},{-337.381f,-130.318f},{-358.768f,-134.595f},{-379.129f,-148.667f}},{-347.390f,12.460f,-167.060f},61},
    {"11-lantern-court",{{-116.455f,-350.868f},{-128.480f,-368.000f},{-109.000f,-336.641f},{-109.000f,-343.778f}},{-154.000f,21.990f,-337.060f},62},
    {"12-west-gardens-belvedere",{{-668.664f,-393.000f},{-651.600f,-387.370f},{-676.028f,-393.000f},{-661.300f,-393.000f}},{-668.880f,19.180f,-360.470f},62},
    {"13-fortune-exchange",{{292.000f,-256.448f},{308.000f,-248.942f},{250.560f,-248.000f},{257.669f,-248.000f}},{280.200f,25.960f,-201.500f},65},
    {"14-twin-skyline",{{263.341f,132.000f},{251.442f,148.000f},{268.906f,56.606f},{270.567f,132.000f}},{186.720f,41.410f,89.230f},65},
    {"15-ocean-needle",{{593.122f,-142.000f},{565.101f,-66.139f},{565.696f,-57.203f},{626.671f,11.000f}},{678.080f,49.340f,-76.190f},65},
    {"16-mill-coop-hall",{{-649.500f,154.200f},{-648.643f,129.100f},{-640.500f,162.836f},{-649.500f,146.821f}},{-630.450f,6.970f,142.120f},65},
    {"17-ocean-terrace",{{638.592f,132.000f},{631.166f,148.000f},{642.000f,208.984f},{631.201f,132.000f}},{675.670f,27.400f,168.810f},72},
    {"18-azure-palace",{{638.716f,308.000f},{642.000f,363.501f},{640.900f,301.222f},{653.667f,290.900f}},{680.340f,28.180f,333.090f},68},
    {"19-west-port-foundry",{{-801.000f,686.337f},{-801.000f,758.230f},{-801.000f,750.866f},{-801.000f,693.701f}},{-751.220f,19.970f,722.060f},65},
    {"20-grain-elevators",{{248.500f,773.400f},{248.500f,672.002f},{248.500f,766.351f},{248.500f,679.050f}},{208.770f,17.900f,722.610f},60},
    {"21-south-port-powerhouse",{{786.953f,818.500f},{709.050f,818.500f},{716.099f,818.500f},{702.002f,818.500f}},{747.970f,12.540f,776.660f},54},
    {"22-dock-signal-tower",{{863.649f,628.500f},{856.600f,628.500f},{870.697f,628.500f},{891.400f,611.500f}},{863.500f,15.420f,594.000f},65},
    {"23-ferry-quay-hall",{{877.303f,818.500f},{842.000f,820.600f},{841.000f,827.677f},{851.901f,818.500f}},{861.500f,5.020f,829.500f},61},
    {"24-boardwalk-belvedere",{{858.000f,-65.214f},{858.000f,-37.591f},{841.000f,-63.386f},{841.000f,-38.841f}},{850.950f,4.910f,-51.000f},61}
,
    {"25-civic-offices-skyline",{{-378.000f,35.679f},{-378.000f,46.273f},{-378.000f,23.316f},{-376.111f,11.100f}},{-303.000f,27.800f,35.500f},58},
    {"26-palace-theatre-house-skyline",{{-297.874f,-122.416f},{-389.273f,-137.000f},{-401.545f,-137.000f},{-378.000f,-221.642f}},{-347.391f,15.491f,-167.062f},56},
    {"27-fortune-exchange-skyline",{{292.000f,-287.620f},{356.502f,-248.000f},{308.000f,-287.934f},{287.752f,-298.547f}},{280.203f,29.058f,-201.500f},60},
    {"28-twin-skyline-skyline",{{232.000f,-75.727f},{235.260f,255.600f},{248.000f,-75.982f},{248.000f,254.592f}},{186.719f,46.788f,89.234f},54},
    {"29-ocean-needle-skyline",{{820.500f,-30.420f},{812.969f,-11.000f},{805.806f,-158.000f},{803.418f,11.000f}},{678.078f,52.804f,-76.188f},55},
    {"30-ocean-terrace-skyline",{{676.274f,78.000f},{688.645f,78.000f},{699.409f,78.000f},{711.781f,78.000f}},{675.672f,29.831f,168.812f},61},
    {"31-azure-palace-skyline",{{642.000f,245.744f},{642.000f,233.471f},{658.000f,262.925f},{642.000f,262.925f}},{680.344f,32.630f,333.094f},62}
};
// Two surveyed distances at each recent crown and the candidate site.
static const LandmarkShot pairedViews[]={
    {"civic-street",{-268.415f,-11},{-303,31,24},61},
    {"civic-skyline",{-378,165.962f},{-303,40,24},49},
    {"powerhouse-street",{716.099f,818.5f},{743,17,775},57},
    {"powerhouse-skyline",{820.5f,668.269f},{747,19,776},47},
    {"dock-street",{863.649f,628.5f},{863.5f,17,594},61},
    {"dock-skyline",{841,466.139f},{863.5f,19,594},47},
    {"terrace-street",{638.592f,132},{674,31,169},72},
    {"terrace-skyline",{658,22.832f},{674,38,169},54}
};

// The native review counts Metal encoder calls during a bounded command-buffer
// submission. Test only: forward each call to the original Metal implementation.
static _Atomic BOOL measureDraws;
static _Atomic NSUInteger submittedDraws;
static _Thread_local NSUInteger drawDepth;

#define HookDraw(selector, types, args, ...) do { \
    SEL command=(selector); \
    Method method=class_getInstanceMethod(encoderClass,command); \
    HCheck(method); \
    void (*original) types=(void *)method_getImplementation(method); \
    IMP replacement=imp_implementationWithBlock(^(id encoder, __VA_ARGS__) { \
        if (drawDepth++==0 && atomic_load(&measureDraws)) atomic_fetch_add(&submittedDraws,1); \
        original args; \
        drawDepth--; \
    }); \
    class_replaceMethod(encoderClass,command,replacement,method_getTypeEncoding(method)); \
} while(0)

static void InstallDrawCounters(id<MTLCommandQueue> queue,MTLRenderPassDescriptor *pass) {
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder=[commands renderCommandEncoderWithDescriptor:pass];
    HCheck(encoder);
    Class encoderClass=object_getClass(encoder);
    [encoder endEncoding];
    HookDraw(@selector(drawPrimitives:vertexStart:vertexCount:),
             (id,SEL,MTLPrimitiveType,NSUInteger,NSUInteger), (encoder,command,type,start,count),
             MTLPrimitiveType type,NSUInteger start,NSUInteger count);
    HookDraw(@selector(drawPrimitives:vertexStart:vertexCount:instanceCount:),
             (id,SEL,MTLPrimitiveType,NSUInteger,NSUInteger,NSUInteger), (encoder,command,type,start,count,instances),
             MTLPrimitiveType type,NSUInteger start,NSUInteger count,NSUInteger instances);
    HookDraw(@selector(drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:),
             (id,SEL,MTLPrimitiveType,NSUInteger,NSUInteger,NSUInteger,NSUInteger), (encoder,command,type,start,count,instances,base),
             MTLPrimitiveType type,NSUInteger start,NSUInteger count,NSUInteger instances,NSUInteger base);
    HookDraw(@selector(drawPrimitives:indirectBuffer:indirectBufferOffset:),
             (id,SEL,MTLPrimitiveType,id,NSUInteger), (encoder,command,type,buffer,offset),
             MTLPrimitiveType type,id buffer,NSUInteger offset);
    HookDraw(@selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:),
             (id,SEL,MTLPrimitiveType,NSUInteger,MTLIndexType,id,NSUInteger), (encoder,command,type,count,indexType,indices,offset),
             MTLPrimitiveType type,NSUInteger count,MTLIndexType indexType,id indices,NSUInteger offset);
    HookDraw(@selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:),
             (id,SEL,MTLPrimitiveType,NSUInteger,MTLIndexType,id,NSUInteger,NSUInteger), (encoder,command,type,count,indexType,indices,offset,instances),
             MTLPrimitiveType type,NSUInteger count,MTLIndexType indexType,id indices,NSUInteger offset,NSUInteger instances);
    HookDraw(@selector(drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:),
             (id,SEL,MTLPrimitiveType,NSUInteger,MTLIndexType,id,NSUInteger,NSUInteger,NSInteger,NSUInteger),
             (encoder,command,type,count,indexType,indices,offset,instances,vertex,instance),
             MTLPrimitiveType type,NSUInteger count,MTLIndexType indexType,id indices,NSUInteger offset,NSUInteger instances,NSInteger vertex,NSUInteger instance);
    HookDraw(@selector(drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:),
             (id,SEL,MTLPrimitiveType,MTLIndexType,id,NSUInteger,id,NSUInteger), (encoder,command,type,indexType,indices,offset,buffer,indirectOffset),
             MTLPrimitiveType type,MTLIndexType indexType,id indices,NSUInteger offset,id buffer,NSUInteger indirectOffset);
}
#undef HookDraw

static void PrintResidentFrame(id<MTLDevice> device,const char *name) {
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS);
    malloc_statistics_t heap={0};
    malloc_zone_statistics(NULL,&heap);
    NSUInteger gpu=device.currentAllocatedSize, draws=atomic_load(&submittedDraws);
    HCheck(draws>0);
    printf("RESIDENT %s physicalBytes=%llu mallocLiveBytes=%zu metalAllocatedBytes=%lu metalPrimitiveSubmissions=%lu\n",
           name,(unsigned long long)vm.phys_footprint,heap.size_in_use,(unsigned long)gpu,(unsigned long)draws);
}

static MTLRenderPassDescriptor *LandmarkRenderPass(id<MTLDevice> device) {
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    const MTLPixelFormat formats[]={MTLPixelFormatBGRA8Unorm,MTLPixelFormatDepth32Float};
    for (NSUInteger i=0;i<2;i++) {
        MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[i]
                                                                                          width:1280 height:768 mipmapped:NO];
        descriptor.storageMode=MTLStorageModePrivate;
        descriptor.usage=MTLTextureUsageRenderTarget;
        MTLRenderPassAttachmentDescriptor *attachment=pass.colorAttachments[0];
        if (i==1) attachment=pass.depthAttachment;
        attachment.texture=[device newTextureWithDescriptor:descriptor];
        HCheck(attachment.texture);
        attachment.loadAction=MTLLoadActionClear;
        attachment.storeAction=i==0 ? MTLStoreActionStore : MTLStoreActionDontCare;
    }
    pass.depthAttachment.clearDepth=1;
    return pass;
}

static BOOL HasObserver(HWorld *w, simd_float2 eye, simd_float3 target) {
    if(![w clear:eye radius:.38f])return NO;
    simd_float2 forward=simd_normalize(target.xz-eye),side={-forward.y,forward.x};
    const simd_float2 offsets[]={-forward*2.5f,-forward*4.f,-forward*2.f+side*2.f,-forward*2.f-side*2.f};
    for(NSUInteger i=0;i<sizeof(offsets)/sizeof(*offsets);i++) if([w clear:eye+offsets[i] radius:.38f])return YES;
    return NO;
}
static void Shot(HWorld *w,HRenderer *view,SCNRenderer *r,NSURL *out,LandmarkShot shot,BOOL place,LCCityScenery *city,id<MTLCommandQueue> queue,MTLRenderPassDescriptor *pass) {
    @autoreleasepool {
        HCheck([w clear:shot.eye radius:.38f]);
        simd_float2 forward=simd_normalize(shot.target.xz-shot.eye),side={-forward.y,forward.x};
        if(place) {
            // A legal documentary camera is in front of the observer, never
            // inside a still-visible third-person head or through a wall.
            const simd_float2 offsets[]={-forward*2.5f,-forward*4.f,-forward*2.f+side*2.f,-forward*2.f-side*2.f};
            BOOL found=NO;
            for(NSUInteger i=0;i<sizeof(offsets)/sizeof(*offsets);i++) {
                simd_float2 position=shot.eye+offsets[i];
                if([w clear:position radius:.38f]) { [w.player enter:HActivityOnFoot vehicle:nil at:position];found=YES;break; }
            }
            HCheck(found);
        }
        HCheck(simd_distance(w.player.position,shot.eye)>1.5f && simd_distance(w.player.position,shot.eye)<4.2f);
        w.cameraYaw=HBearing(shot.target.xz-shot.eye);
        CGSize size=CGSizeMake(1280,768);
        float ground=[w.city bed:shot.eye];
        HCheck(isfinite(ground));
        SCNNode *orientation=[SCNNode node];
        simd_float3 eye={shot.eye.x,ground+1.7f,shot.eye.y};
        orientation.simdPosition=eye;
        [orientation lookAt:SCNVector3Make(shot.target.x,shot.target.y,shot.target.z)];
        const simd_float4x4 pose=orientation.simdTransform;
        SCNNode *cam=r.pointOfView;
        cam.camera.fieldOfView=shot.field;
        [view updateWorld:w dt:.05f viewport:size cameraPose:&pose];
        for (int wait=0;wait<500&&!city.buildingsReady;wait++) {
            [NSThread sleepForTimeInterval:.01];
            @autoreleasepool { [view updateWorld:w dt:0 viewport:size cameraPose:&pose]; }
        }
        HCheck(city.buildingsReady);
        // Required street cells mount synchronously. Finish the surrounding
        // prefetch jobs too so their temporary buffers cannot skew residency.
        NSOperationQueue *streetQueue=[city valueForKey:@"streetQueue"];
        HCheck([streetQueue isKindOfClass:NSOperationQueue.class]);
        [streetQueue waitUntilAllOperationsAreFinished];
        HCheck(streetQueue.operationCount==0);
        for (int axis=0;axis<4;axis++)
            HCheck(simd_distance(cam.simdTransform.columns[axis],pose.columns[axis])<.001f);
        HCheck(fabs(cam.camera.fieldOfView-shot.field)<.01f);
        [SCNTransaction flush];
        if (queue) {
            @autoreleasepool {
                id<MTLCommandBuffer> commands=[queue commandBuffer];
                HCheck(commands);
                atomic_store(&submittedDraws,0);
                atomic_store(&measureDraws,YES);
                [r renderAtTime:w.elapsed viewport:CGRectMake(0,0,size.width,size.height)
                   commandBuffer:commands passDescriptor:pass];
                [commands commit];
                [commands waitUntilCompleted];
                atomic_store(&measureDraws,NO);
                HCheck(commands.status==MTLCommandBufferStatusCompleted);
            }
            PrintResidentFrame(queue.device,shot.name);
            if (!out) return;
        }
        NSImage *image=[r snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
        NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
        HCheck(bitmap);NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSString *file=[NSString stringWithFormat:@"%s.png",shot.name];
        HCheck([png writeToURL:[out URLByAppendingPathComponent:file] atomically:YES]);
        printf("ACTUAL native eye %s %.3f %.3f %.3f target %.3f %.3f %.3f FOV %.1f observer %.3f %.3f street and building LOD settled\n",shot.name,
               cam.simdPosition.x,cam.simdPosition.y,cam.simdPosition.z,shot.target.x,shot.target.y,shot.target.z,shot.field,w.player.position.x,w.player.position.y);fflush(stdout);
    }
}
int main(int argc,char **argv) { @autoreleasepool {
    HCheck(argc==4);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    BOOL candidate=!strcmp(argv[3],"candidate");
    BOOL paired=!strcmp(argv[3],"paired");
    BOOL measure=!strcmp(argv[3],"measure");
    HCheck(candidate||paired||measure||!strcmp(argv[3],"baseline"));
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil]);
    NSError *error=nil;HWorld *w=[[HWorld alloc]initWithDirectory:map content:nil error:&error];HCheck(w&&!error);
    // Build actual host once per case. No extra scene/mesh or local fake models.
    WorldScene *worldScene=nil;
    HRenderer *view=HTestRendererWithScene(w,&worldScene);
    LCCityScenery *city=(LCCityScenery *)worldScene.renderer;
    HCheck([city isKindOfClass:LCCityScenery.class]);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(view&&device);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];HCheck(r);r.scene=view.scene;r.pointOfView=view.camera;
    if (paired||measure) {
        id<MTLCommandQueue> queue=measure ? [device newCommandQueue] : nil;
        HCheck(!measure||queue);
        MTLRenderPassDescriptor *pass=measure ? LandmarkRenderPass(device) : nil;
        if (measure) InstallDrawCounters(queue,pass);
        for (NSUInteger i=0;i<sizeof(pairedViews)/sizeof(*pairedViews);i++)
            Shot(w,view,r,measure ? nil : out,pairedViews[i],YES,city,queue,pass);
        r.pointOfView=nil;r.scene=nil;[SCNTransaction flush];
        puts("PASS paired landmark itinerary");
        return 0;
    }
    for(NSUInteger i=0;i<sizeof(views)/sizeof(*views);i++) Shot(w,view,r,out,views[i],YES,city,nil,nil);
    for(NSUInteger i=0;i<sizeof(itinerary)/sizeof(*itinerary);i++) {
        LandmarkItineraryShot shot=itinerary[i];BOOL found=NO;
        for(NSUInteger j=0;j<4;j++) if(HasObserver(w,shot.eyes[j],shot.target)) {
            Shot(w,view,r,out,(LandmarkShot){shot.name,shot.eyes[j],shot.target,shot.field},YES,city,nil,nil);found=YES;break;
        }
        HCheck(found);
    }
    if(candidate) {
        // Real on-foot input along the existing path across new civic paving
        // to the exterior cathedral doorstep without interacting. No teleport during this walk.
        simd_float2 start={356.5f,50},finish={356.5f,58.4f};
        HCheck([w clear:start radius:.38f]&&[w clear:finish radius:.38f]);
        [w.player enter:HActivityOnFoot vehicle:nil at:start];w.cameraYaw=HBearing(finish-start);
        float travelled=0,maximumLateral=0;simd_float2 previous=start;
        for(int tick=0;tick<480&&simd_distance(w.player.position,finish)>.13f;tick++) @autoreleasepool {
            simd_float2 delta=finish-w.player.position,forward=HForward(w.cameraYaw),right={-forward.y,forward.x};
            simd_float2 motion=simd_normalize(delta)*fminf(1,simd_length(delta)*3);
            [w tick:(HarborInput){.move={simd_dot(motion,right),simd_dot(motion,forward)}} dt:1.f/60 aspect:16.f/9];
            travelled+=simd_distance(previous,w.player.position);previous=w.player.position;
            maximumLateral=fmaxf(maximumLateral,fabsf(previous.x-start.x));
        }
        HCheck(simd_distance(w.player.position,finish)<.16f && travelled>8 && maximumLateral<.22f);
        // Closed architectural entrance remains an actual physical wall; no
        // invented inside-space teleport or advertised open hotel/cathedral.
        HCheck(![w clear:(simd_float2){356.5f,60.1f} radius:.38f]);
        printf("PASS actual civic walk %.3fm to exterior cathedral doorstep, max lateral %.3fm\n",travelled,maximumLateral);
        LandmarkShot entrance={"07-civic-doorstep",w.player.position-(simd_float2){0,2.5f},{356.5f,6,59.2f},72};
        Shot(w,view,r,out,entrance,NO,city,nil,nil);
    }
    r.pointOfView=nil;r.scene=nil;[SCNTransaction flush];
    puts("PASS actual native landmark street review");return 0;
} }
