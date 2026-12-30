#import "Checks.h"
#import "Shared.h"
#import "../cgame/HCharacterVisual.h"
#import "../../../plugins/locomotion/review/LocomotionReview.h"
#import "../../../tools/review/NativeSceneMovie.h"

// MARK: - Independent shoe measurement

typedef struct {
    NSUInteger index;
    simd_float2 previous;
    float drift, worst;
    BOOL planted;
} ShoeTrace;

static simd_float3 Vertex(SCNGeometrySource *source, NSUInteger i) {
    float p[3];
    memcpy(p,(const uint8_t *)source.data.bytes+source.dataOffset+i*source.dataStride,sizeof(p));
    return (simd_float3){p[0],p[1],p[2]};
}

// Measure the same lowest skinned bind-side point throughout each flat plant.
// Both tracks start in a neutral, facing-forward stance.
static void Measure(SCNNode *node, ShoeTrace shoes[2], unsigned mask, BOOL first) {
    SCNGeometrySource *source = [node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    HCheck(source.vectorCount && source.floatComponents && source.bytesPerComponent==sizeof(float));
    if (first) {
        float lowest[2] = {INFINITY,INFINITY};
        for (NSUInteger i=0; i<source.vectorCount; ++i) {
            simd_float3 p = Vertex(source,i);
            int side = p.x < 0;
            if (p.y < lowest[side]) { lowest[side] = p.y; shoes[side].index = i; }
        }
        HCheck(isfinite(lowest[0]) && isfinite(lowest[1]));
    }
    for (int i=0; i<2; ++i) {
        ShoeTrace *shoe = &shoes[i];
        simd_float3 world = [node simdConvertPosition:Vertex(source,shoe->index) toNode:nil];
        BOOL planted = (mask & (1u<<i)) != 0;
        if (shoe->planted && planted) shoe->drift += simd_distance(world.xz,shoe->previous);
        else shoe->drift = 0;
        shoe->worst = fmaxf(shoe->worst,shoe->drift);
        shoe->planted = planted;
        shoe->previous = world.xz;
    }
}

// Measure posed geometry against the same surface the feet query. Local
// supportY is relative to the visual root and can be negative on a step.
static float TerrainClearance(SCNNode *node, const char *course, float yaw) {
    SCNGeometrySource *source = [node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    HCheck(source.vectorCount && source.floatComponents && source.bytesPerComponent==sizeof(float));
    const simd_float4x4 worldFromNode = node.simdWorldTransform;
    const uint8_t *vertices = source.data.bytes;
    const NSUInteger offset = source.dataOffset, stride = source.dataStride, count = source.vectorCount;
    float clearance = INFINITY;
    for (NSUInteger i=0; i<count; ++i) {
        float p[3];
        memcpy(p,vertices+offset+i*stride,sizeof(p));
        simd_float3 world = simd_mul(worldFromNode,(simd_float4){p[0],p[1],p[2],1}).xyz;
        LocomotionSupport support;
        if (LocomotionReviewSupport((void *)course,world,yaw,0,&support))
            clearance = fminf(clearance,world.y-support.point.y);
    }
    return clearance;
}

// MARK: - Capture

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc<4 || argc>10 || (strcmp(argv[2],"male") && strcmp(argv[2],"female")) ||
        !LocomotionReviewDuration(argv[3])) {
        fprintf(stderr,"usage: locomotion-review NEW_DIRECTORY male|female patrol|extended|stairs|ramp|platforms [VIEW ...]\n");
        return 2;
    }
    NSMutableOrderedSet<NSString *> *views = [NSMutableOrderedSet orderedSet];
    for (int i=4; i<argc; ++i) {
        NSString *name = @(argv[i]);
        if (![LocomotionReviewStage.views containsObject:name] || [views containsObject:name]) {
            fprintf(stderr,"Choose distinct views from %s\n", [LocomotionReviewStage.views componentsJoinedByString:@", "].UTF8String);
            return 2;
        }
        [views addObject:name];
    }
    NSURL *out = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    NSFileManager *files = NSFileManager.defaultManager;
    if ([files fileExistsAtPath:out.path]) { fprintf(stderr,"Choose a new output directory.\n"); return 2; }
    FSSetGame(@"HarborDistrict");
    if (views.count) [NSApplication sharedApplication];
    NSError *error = nil;
    HCharacterVisualLibrary *library = [[HCharacterVisualLibrary alloc] initWithError:&error];
    if (!library) { NSLog(@"%@",error); return 1; }
    NSString *role = [@"patrol-" stringByAppendingString:@(argv[2])];
    id<HCharacterVisual> actor = [library characterWithIdentity:@"player" appearance:role clothVariant:0];
    HCheck(actor.node);
    LocomotionReviewStage *stage = [LocomotionReviewStage new];
    const char *course = argv[3];
    const BOOL terrain = strcmp(course,"patrol") && strcmp(course,"extended");
    [stage prepareCourse:course];
    [stage.root addChildNode:actor.node];
    SCNRenderer *renderer = nil;
    if (views.count) {
        renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        HCheck(renderer.device);
        renderer.scene = stage.scene;
        renderer.pointOfView = stage.camera;
    }
    const BOOL debug = [NSProcessInfo.processInfo.environment[@"LOCOMOTION_DEBUG"] boolValue];
    const CGSize size = {640,960};
    HCheck([files createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:&error]);
    NSMutableArray<NativeSceneMovie *> *movies = [NSMutableArray array];
    for (NSString *name in views) {
        NSURL *url = [out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"mp4"]];
        NativeSceneMovie *movie = [[NativeSceneMovie alloc] initWithURL:url size:size framesPerSecond:30];
        HCheck(movie);
        [movies addObject:movie];
    }
    FILE *csv = fopen([out URLByAppendingPathComponent:@"motion.csv"].fileSystemRepresentation,"wx");
    HCheck(csv);
    fprintf(csv,"tick,action,x_m,z_m,yaw_rad,planted_mask,contacts,left_drift_mm,right_drift_mm,penetration_mm,gap_mm,slip,"
                "root_y_m,left_load,balance_x_m,balance_y_m,balance_z_m,support_x_m,support_y_m,support_z_m,"
                "pelvis_x_m,pelvis_y_m,pelvis_z_m,"
                "support_mask,left_pivot,right_pivot,left_x_m,left_y_m,left_z_m,right_x_m,right_y_m,right_z_m,"
                "motion_node,motion_weight,step_phase\n");
    HPerson *person = [[HPerson alloc] initWithID:@"player" position:0 yaw:0 appearance:@"player"];
    ShoeTrace shoes[2] = {0};
    float penetration = 0;
    int contacts = 0;
    int ticks = (int)lround(60*LocomotionReviewDuration(course));
    for (int tick=0; tick<ticks; ++tick) @autoreleasepool {
        double seconds = tick/60.;
        LocomotionReviewSample sample = LocomotionReviewAt(course,seconds);
        person.speed = tick ? simd_distance(person.position,sample.position.xz)*60 : 0;
        person.position = sample.position.xz;
        person.yaw = (float)M_PI - sample.yaw;
        stage.root.simdPosition = sample.position;
        stage.root.simdOrientation = simd_quaternion(-person.yaw,(simd_float3){0,1,0});
        if (terrain)
            [actor setGroundHeight:sample.position.y query:LocomotionReviewSupport context:(void *)course];
        HCheck([actor playAction:HCharacterActionForActor(person) identity:@"player" player:YES deltaTime:tick ? 1.f/60 : 0]);
        NSDictionary *receipt = actor.animationReceipt;
        HCheck([receipt[@"procedural"] boolValue] && [receipt[@"visible"] boolValue]);
        unsigned mask = [receipt[@"plantedMask"] unsignedIntValue];
        Measure(actor.node,shoes,mask,tick==0);
        LocomotionBipedPose pose;
        simd_float3 target;
        HCheck([actor readBipedPose:&pose landing:&target]);
        float support = terrain ? TerrainClearance(actor.node,course,sample.yaw) : [receipt[@"supportY"] floatValue];
        HCheck(isfinite(support));
        float depth = fmaxf(0,-support);
        penetration = fmaxf(penetration,depth);
        contacts += actor.footContacts;
        fprintf(csv,"%d,%s,%.6f,%.6f,%.6f,%u,%d,%.4f,%.4f,%.4f,%.4f,%d,"
                    "%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%u,%u,%u,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,"
                    "%u,%.6f,%.6f\n",tick,sample.action,
            person.position.x,person.position.y,sample.yaw,mask,actor.footContacts,
            1000*shoes[0].drift,1000*shoes[1].drift,1000*depth,1000*fmaxf(0,support),pose.slip,
            sample.position.y,pose.leftLoad,pose.balancePoint.x,pose.balancePoint.y,pose.balancePoint.z,
            pose.supportPoint.x,pose.supportPoint.y,pose.supportPoint.z,
            pose.pelvisOffset.x,pose.pelvisOffset.y,pose.pelvisOffset.z,
            LocomotionBipedSupportMask(&pose),pose.soles[0].pivot,pose.soles[1].pivot,
            pose.contacts[0].x,pose.contacts[0].y,pose.contacts[0].z,
            pose.contacts[1].x,pose.contacts[1].y,pose.contacts[1].z,
            [receipt[@"motionNode"] unsignedIntValue],[receipt[@"motionWeight"] floatValue],
            [receipt[@"stepPhase"] floatValue]);
        if (tick%2 || !views.count) continue;
        if (debug) [stage showBiped:pose landing:target];
        for (NSUInteger i=0; i<views.count; ++i) @autoreleasepool {
            [stage observe:views[i]];
            [SCNTransaction flush];
            NSImage *image = [renderer snapshotAtTime:seconds withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
            HCheck(image && [movies[i] appendImage:image]);
        }
    }
    HCheck(fclose(csv)==0);
    for (NativeSceneMovie *movie in movies) HCheck(movie.frameCount==ticks/2 && [movie finish]);
    printf("%s %d frames/view, %d contacts, max drift %.3f mm, penetration %.3f mm\n",
           argv[2],views.count ? ticks/2 : 0,contacts,1000*fmaxf(shoes[0].worst,shoes[1].worst),1000*penetration);
    return 0;
}}
