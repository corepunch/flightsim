#import "../SkeletalSceneMotion.h"
#import "../SkeletalStockTracks.h"
#import <Metal/Metal.h>
#include <stdio.h>

static void Require(BOOL condition, NSString *message) {
    if (condition) return;
    fprintf(stderr, "Stock pose check: %s\n", message.UTF8String);
    exit(2);
}

static SCNSkinner *FindSkin(SCNNode *node) {
    if (node.skinner) return node.skinner;
    for (SCNNode *child in node.childNodes) {
        SCNSkinner *skin = FindSkin(child);
        if (skin) return skin;
    }
    return nil;
}

@interface StockPoseRig : NSObject
@property(nonatomic, strong) SCNNode *root;
@property(nonatomic, strong) SCNNode *armature;
@property(nonatomic, strong) SCNSkinner *skin;
@property(nonatomic, copy) NSArray<SCNNode *> *joints;
@end
@implementation StockPoseRig
@end

static StockPoseRig *Mount(SCNNode *model, SCNScene *scene, const SkeletalStockTracks *shape) {
    StockPoseRig *rig = [StockPoseRig new];
    rig.root = SkeletalCloneRig(model);
    rig.armature = [rig.root childNodeWithName:@"Armature" recursively:YES];
    rig.skin = FindSkin(rig.root);
    Require(rig.armature && rig.skin, @"Cloned stock armature and attached skin");
    NSMutableArray *joints = [NSMutableArray arrayWithCapacity:shape->jointCount];
    for (uint32_t j = 0; j < shape->jointCount; ++j) {
        const char *path = SkeletalStockTracksJointPath(shape, j);
        const char *slash = strrchr(path, '/');
        uint32_t parent = SkeletalStockTracksJointParent(shape, j);
        SCNNode *container = parent == UINT32_MAX ? rig.armature : joints[parent];
        NSString *name = [NSString stringWithUTF8String:slash ? slash + 1 : path];
        SCNNode *joint = [container childNodeWithName:name recursively:NO];
        Require(joint && joint.parentNode == container,
            [NSString stringWithFormat:@"Missing stock joint %s under %@ with children %@", path, container.name,
                [container.childNodes valueForKey:@"name"]]);
        [joints addObject:joint];
    }
    rig.joints = joints;
    [scene.rootNode addChildNode:rig.root];
    return rig;
}

static float MatrixDifference(simd_float4x4 a, simd_float4x4 b) {
    float difference = 0;
    for (unsigned column = 0; column < 4; ++column) {
        simd_float4 delta = simd_abs(a.columns[column] - b.columns[column]);
        for (unsigned lane = 0; lane < 4; ++lane) {
            if (!isfinite(delta[lane])) return INFINITY;
            difference = fmaxf(difference, delta[lane]);
        }
    }
    return difference;
}

static void CheckBinding(StockPoseRig *reference, StockPoseRig *candidate) {
    NSArray *a = reference.skin.bones, *b = candidate.skin.bones;
    NSArray *inverseA = reference.skin.boneInverseBindTransforms, *inverseB = candidate.skin.boneInverseBindTransforms;
    Require(a.count && a.count == b.count && a.count == inverseA.count && a.count == inverseB.count,
            @"Same nonempty skin palette and inverse binds");
    Require(MatrixDifference(SCNMatrix4ToMat4(reference.skin.baseGeometryBindTransform),
                             SCNMatrix4ToMat4(candidate.skin.baseGeometryBindTransform)) == 0, @"Same geometry bind transform");
    for (NSUInteger i = 0; i < a.count; ++i) {
        NSUInteger j = [reference.joints indexOfObjectIdenticalTo:a[i]];
        Require(j != NSNotFound && candidate.joints[j] == b[i] && a[i] != b[i],
                [NSString stringWithFormat:@"Matching, actor-owned skin palette entry %lu", (unsigned long)i]);
        Require(MatrixDifference(SCNMatrix4ToMat4([inverseA[i] SCNMatrix4Value]),
                                 SCNMatrix4ToMat4([inverseB[i] SCNMatrix4Value])) == 0,
                @"Same source inverse bind at corresponding joint");
    }
    for (NSUInteger j = 0; j < reference.joints.count; ++j) {
        Require(MatrixDifference(reference.joints[j].simdTransform, candidate.joints[j].simdTransform) == 0,
                @"Same local rest transform before playback");
    }
}

typedef struct {
    float local, world, pointMetres, skin;
    NSUInteger joint;
} PoseError;

static PoseError ComparePose(StockPoseRig *reference, StockPoseRig *candidate) {
    PoseError error = {0};
    for (NSUInteger j = 0; j < reference.joints.count; ++j) {
        SCNNode *a = reference.joints[j].presentationNode, *b = candidate.joints[j].presentationNode;
        Require(a && b, @"Both rigs have live SceneKit presentation nodes");
        float local = MatrixDifference(a.simdTransform, b.simdTransform);
        if (local > error.local) { error.local = local; error.joint = j; }
        error.world = fmaxf(error.world, MatrixDifference(a.simdWorldTransform, b.simdWorldTransform));
        float distance = simd_distance(a.simdWorldPosition, b.simdWorldPosition);
        error.pointMetres = fmaxf(error.pointMetres, isfinite(distance) ? distance : INFINITY);
    }
    NSArray *inverse = reference.skin.boneInverseBindTransforms;
    for (NSUInteger i = 0; i < inverse.count; ++i) {
        simd_float4x4 bind = SCNMatrix4ToMat4([inverse[i] SCNMatrix4Value]);
        simd_float4x4 a = simd_mul(reference.skin.bones[i].presentationNode.simdWorldTransform, bind);
        simd_float4x4 b = simd_mul(candidate.skin.bones[i].presentationNode.simdWorldTransform, bind);
        error.skin = fmaxf(error.skin, MatrixDifference(a, b));
    }
    return error;
}

static BOOL ReportPose(NSString *label, PoseError error, StockPoseRig *rig) {
    BOOL within = error.local <= .003f && error.world <= .004f && error.pointMetres <= .003f && error.skin <= .004f;
    printf("stock pose %-24s local %.7f world %.7f joint-metres %.7f skin %.7f worst-joint %s %s\n",
        label.UTF8String, error.local, error.world, error.pointMetres, error.skin,
        rig.joints[error.joint].name.UTF8String, within ? "PASS" : "DIFF");
    return within;
}

static BOOL CompareTracks(NSArray<NSDictionary *> *a, NSArray<NSDictionary *> *b) {
    if (a.count != b.count) return NO;
    for (NSDictionary *reference in a) {
        NSDictionary *candidate = nil;
        for (NSDictionary *track in b) if ([track[@"key"] isEqual:reference[@"key"]]) candidate = track;
        if (!candidate) return NO;
        for (NSString *key in @[@"elapsed", @"duration", @"weight", @"speed"]) {
            double delta = [reference[key] doubleValue] - [candidate[key] doubleValue];
            if (!isfinite(delta) || fabs(delta) > 1e-6) return NO;
        }
    }
    return YES;
}

static void Evaluate(SCNRenderer *renderer, double *time) {
    [SCNTransaction flush];
    *time += 1.0 / 60;
    [renderer updateAtTime:*time];
}

static NSDictionary<NSNumber *, SkeletalClip *> *LoadClips(SkeletalClipLibrary *library, NSURL *people, NSArray<NSString *> *names) {
    NSMutableDictionary *clips = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < names.count; ++i) {
        NSString *name = names[i];
        NSURL *url = [people URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"usdz"]];
        BOOL looping = i < 3;
        NSError *error = nil;
        SkeletalClip *clip = [library clipAtURL:url armature:@"Armature" looping:looping
            blendDuration:.14 trackKey:name usesPlayerClock:NO error:&error];
        Require(clip != nil, [NSString stringWithFormat:@"Register %@ (%@)", name, error]);
        clips[@(i)] = clip;
    }
    return clips;
}

static BOOL CheckSingleClips(NSDictionary *referenceClips, NSDictionary *candidateClips,
                            NSArray<NSString *> *names, StockPoseRig *a, StockPoseRig *b,
                            SCNRenderer *renderer, double *time) {
    SkeletalPlayer *reference = [[SkeletalPlayer alloc] initWithNode:a.armature clips:referenceClips];
    SkeletalPlayer *candidate = [[SkeletalPlayer alloc] initWithNode:b.armature clips:candidateClips];
    Require(reference && candidate.usesStockTracks, @"Confirmed SceneKit and direct typed playback");
    BOOL within = YES;
    float walkMotion = 0;
    SCNNode *foot = [a.armature childNodeWithName:@"L_Foot" recursively:YES];
    for (NSUInteger i = 0; i < names.count; ++i) {
        [reference reset];
        [candidate reset];
        double duration = [referenceClips[@(i)] duration], typedDuration = [candidateClips[@(i)] duration];
        printf("stock duration %-20s SceneKit %.9f typed %.9f\n", names[i].UTF8String, duration, typedDuration);
        within &= fabs(duration - typedDuration) <= 1e-6;
        double seconds[] = {-0.03, 0, 1.0/30, duration*.217, duration*.543, duration, 1.41*duration};
        simd_float3 initial = {0, 0, 0};
        for (NSUInteger j = 0; j < sizeof(seconds) / sizeof(*seconds); ++j) {
            SkeletalFrame frame = {i, seconds[j]};
            [reference applyFrame:frame];
            [candidate applyFrame:frame];
            Evaluate(renderer, time);
            Require(a.armature.animationKeys.count == 1 && !b.armature.animationKeys.count,
                    @"Candidate binds the live bones without SceneKit animation players");
            NSString *label = [NSString stringWithFormat:@"%@ %.5fs", names[i], seconds[j]];
            within &= ReportPose(label, ComparePose(a, b), a);
            within &= CompareTracks(reference.trackReceipt, candidate.trackReceipt);
            if ([names[i] isEqual:@"walk"]) {
                simd_float3 current = foot.presentationNode.simdWorldPosition;
                if (j == 0) initial = current;
                walkMotion = fmaxf(walkMotion, simd_distance(initial, current));
            }
        }
    }
    printf("stock SceneKit walk presentation witness %.7f metres\n", walkMotion);
    within &= walkMotion > .07f;
    [reference reset];
    [candidate reset];
    return within;
}

static BOOL CheckFadeSweep(NSDictionary *referenceClips, NSDictionary *candidateClips, NSArray<NSString *> *names,
                           StockPoseRig *a, StockPoseRig *b, SCNRenderer *renderer, double *time) {
    SkeletalPlayer *reference = [[SkeletalPlayer alloc] initWithNode:a.armature clips:referenceClips];
    SkeletalPlayer *candidate = [[SkeletalPlayer alloc] initWithNode:b.armature clips:candidateClips];
    Require(reference && candidate.usesStockTracks, @"Live native and typed fade players");
    BOOL within = YES;
    const NSUInteger pairs[][2] = {{1, 2}, {2, 1}, {1, 4}, {4, 1}};
    for (NSUInteger i = 0; i < sizeof(pairs) / sizeof(*pairs); ++i) {
        [reference reset];
        [candidate reset];
        NSUInteger from = pairs[i][0], to = pairs[i][1];
        SkeletalFrame outgoing = {from, [referenceClips[@(from)] duration] * .31};
        SkeletalFrame incoming = {to, [referenceClips[@(to)] duration] * .42};
        [reference applyFrame:outgoing];
        [candidate applyFrame:outgoing];
        Evaluate(renderer, time);
        for (NSUInteger step = 1; step <= 4; ++step) {
            [reference applyFrame:incoming deltaTime:.14 / 4];
            [candidate applyFrame:incoming deltaTime:.14 / 4];
            Evaluate(renderer, time);
            NSString *label = [NSString stringWithFormat:@"%@ to %@ %lu/4", names[from], names[to], (unsigned long)step];
            within &= ReportPose(label, ComparePose(a, b), a);
            within &= CompareTracks(reference.trackReceipt, candidate.trackReceipt);
        }
    }
    [reference reset];
    [candidate reset];
    return within;
}

static void TraceRoutePelvis(SCNNode *node, const char *label) {
    SCNNode *presentation=node.presentationNode;
    simd_float4x4 matrix=presentation.simdTransform;
    simd_float4 rotation=presentation.simdOrientation.vector;
    simd_float3 scale=presentation.simdScale;
    printf("route pelvis %s",label);
    for (unsigned col=0;col<3;col++)
        printf(" %.9f %.9f %.9f",matrix.columns[col].x,matrix.columns[col].y,matrix.columns[col].z);
    printf(" q %.9f %.9f %.9f %.9f scale %.9f %.9f %.9f",rotation.x,rotation.y,rotation.z,rotation.w,
           scale.x,scale.y,scale.z);
    puts("");
}

static void DrawRoutePose(SCNRenderer *renderer, id<MTLCommandQueue> queue, MTLRenderPassDescriptor *pass, double time) {
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    [renderer renderAtTime:time viewport:CGRectMake(0,0,192,192) commandBuffer:commands passDescriptor:pass];
    [commands commit];
    [commands waitUntilCompleted];
    Require(commands.status==MTLCommandBufferStatusCompleted,@"Completed native route probe draw");
}

static void TraceRouteContributions(SCNNode *armature, SCNNode *pelvis, SCNRenderer *renderer, double time) {
    NSArray<NSString *> *keys=armature.animationKeys;
    NSMutableArray<SCNAnimationPlayer *> *players=[NSMutableArray arrayWithCapacity:keys.count];
    NSMutableArray<NSNumber *> *weights=[NSMutableArray arrayWithCapacity:keys.count];
    for (NSString *key in keys) {
        SCNAnimationPlayer *player=[armature animationPlayerForKey:key];
        [players addObject:player];
        [weights addObject:@(player.blendFactor)];
        printf("route source %s %.9f %.9f\n",key.UTF8String,player.animation.timeOffset,player.blendFactor);
    }
    for (NSUInteger count=0;count<=players.count;count++) {
        for (NSUInteger i=0;i<players.count;i++) players[i].blendFactor=i<count?weights[i].doubleValue:0;
        [SCNTransaction flush];
        [renderer updateAtTime:time];
        TraceRoutePelvis(pelvis,[NSString stringWithFormat:@"native prefix %lu",(unsigned long)count].UTF8String);
    }
    for (NSUInteger selected=0;selected<players.count;selected++) {
        for (NSUInteger i=0;i<players.count;i++) players[i].blendFactor=i==selected?1:0;
        [SCNTransaction flush];
        [renderer updateAtTime:time];
        TraceRoutePelvis(pelvis,[NSString stringWithFormat:@"native solo %@",keys[selected]].UTF8String);
    }
    for (NSUInteger i=0;i<players.count;i++) players[i].blendFactor=weights[i].doubleValue;
    [SCNTransaction flush];
    [renderer updateAtTime:time];
}

static BOOL CheckCapturedRouteFades(NSDictionary *referenceClips, NSDictionary *candidateClips,
                                    StockPoseRig *a, StockPoseRig *b, SCNRenderer *renderer, double *time) {
    SkeletalPlayer *reference = [[SkeletalPlayer alloc] initWithNode:a.armature clips:referenceClips];
    SkeletalPlayer *candidate = [[SkeletalPlayer alloc] initWithNode:b.armature clips:candidateClips];
    Require(reference && candidate.usesStockTracks, @"Live imported and typed route fade players");
    id<MTLCommandQueue> queue=nil;
    MTLRenderPassDescriptor *pass=nil;
    SCNNode *oldCamera=renderer.pointOfView;
    SCNNode *camera=nil;
    if (getenv("STOCK_POSE_ROUTE_DRAW")) {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        queue=[device newCommandQueue];
        pass=[MTLRenderPassDescriptor renderPassDescriptor];
        MTLTextureDescriptor *color=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                      width:192 height:192 mipmapped:NO];
        MTLTextureDescriptor *depth=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                                                                      width:192 height:192 mipmapped:NO];
        color.usage=depth.usage=MTLTextureUsageRenderTarget;
        color.storageMode=depth.storageMode=MTLStorageModePrivate;
        pass.colorAttachments[0].texture=[device newTextureWithDescriptor:color];
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;
        pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        pass.depthAttachment.texture=[device newTextureWithDescriptor:depth];
        pass.depthAttachment.clearDepth=1;
        pass.depthAttachment.loadAction=MTLLoadActionClear;
        Require(queue && pass.colorAttachments[0].texture && pass.depthAttachment.texture,@"Native route probe target");
        camera=SCNNode.node;
        camera.camera=[SCNCamera camera];
        camera.position=SCNVector3Make(0,1,5);
        [renderer.scene.rootNode addChildNode:camera];
        renderer.pointOfView=camera;
    }
    NSArray<SkeletalPlayer *> *players = @[reference, candidate];
    const NSTimeInterval step = 1.f / 60;
    // Sample offsets from the first interrupted fade and the steady walk-to-run
    // fade of the rendered city route. Clip order is idle, walk, and run.
    const double openingWalk[] = {.569034923, .586514803, .612733772, .647698118};
    const double openingRun[][2] = {
        {.665446581, .347546674}, {.686743751, .360209855}, {.711592502, .374984788},
        {.739989709, .391869615}, {.771935177, .410864217}, {.807432231, .431970573},
        {.846477513, .455186687}, {.889073858, .480514243},
    };
    const double laterRun[][2] = {
        {.661536147, .345221550}, {.683891960, .358514196}, {.709799660, .373918774},
        {.739255819, .391433247}, {.772261883, .411058474}, {.808819193, .432795253},
        {.848925908, .456642490}, {.892185953, .482364679},
    };
    BOOL within = YES;
    for (NSUInteger sequence = 0; sequence < 2; ++sequence) {
        SkeletalFrame initial = sequence ? (SkeletalFrame){1, .642727569} : (SkeletalFrame){0, 1.220313640};
        for (SkeletalPlayer *player in players) {
            [player reset];
            [player applyFrame:initial];
        }
        Evaluate(renderer, time);
        if (sequence == 0) {
            for (NSUInteger i = 0; i < sizeof(openingWalk) / sizeof(*openingWalk); ++i) {
                for (SkeletalPlayer *player in players) [player applyFrame:(SkeletalFrame){1, openingWalk[i]} deltaTime:step];
                Evaluate(renderer, time);
            }
        }
        const double (*elapsed)[2] = sequence ? laterRun : openingRun;
        for (NSUInteger i = 0; i < sizeof(openingRun) / sizeof(*openingRun); ++i) {
            for (SkeletalPlayer *player in players) {
                [player beginManualPoseUpdate];
                [player applyFrame:(SkeletalFrame){2, elapsed[i][1]} deltaTime:step];
                [player sampleFrame:(SkeletalFrame){1, elapsed[i][0]}];
                [player endManualPoseUpdate];
            }
            if (queue) { [SCNTransaction flush]; *time+=1.0/60; DrawRoutePose(renderer,queue,pass,*time); }
            else Evaluate(renderer, time);
            NSString *label = [NSString stringWithFormat:@"route fade %lu step %lu", (unsigned long)sequence + 1, (unsigned long)i + 1];
            within &= ReportPose(label, ComparePose(a, b), a);
            within &= CompareTracks(reference.trackReceipt, candidate.trackReceipt);
            SCNNode *oldPelvis=[a.armature childNodeWithName:@"Pelvis" recursively:YES];
            SCNNode *newPelvis=[b.armature childNodeWithName:@"Pelvis" recursively:YES];
            TraceRoutePelvis(oldPelvis,"native");
            TraceRoutePelvis(newPelvis,"typed");
            if (queue) DrawRoutePose(renderer,queue,pass,*time);
            else [renderer updateAtTime:*time];
            TraceRoutePelvis(oldPelvis,"native second evaluation");
            if (!queue && (i==1 || i==7)) TraceRouteContributions(a.armature,oldPelvis,renderer,*time);
        }
        SkeletalFrame endpoint = {2, sequence ? .508086867 : .506237649};
        for (SkeletalPlayer *player in players) [player applyFrame:endpoint deltaTime:step];
        Evaluate(renderer, time);
        within &= ReportPose(@"route fade endpoint", ComparePose(a, b), a);
        within &= CompareTracks(reference.trackReceipt, candidate.trackReceipt);
    }
    [reference reset];
    [candidate reset];
    if (camera) { renderer.pointOfView=oldCamera; [camera removeFromParentNode]; }
    return within;
}

static NSDictionary<NSString *, SkeletalSceneTake *> *Takes(NSDictionary *clips, NSArray<NSString *> *names) {
    NSMutableDictionary *takes = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < names.count; ++i) {
        SkeletalClip *clip = clips[@(i)];
        BOOL gait = i == 1 || i == 2;
        SkeletalMotionTiming timing = {clip.duration, gait ? (.6 + .3*i) : 0, gait ? .12*i : 0, 1, i < 3};
        NSArray *contacts = gait ? @[@(timing.stancePhase), @(timing.stancePhase + .5)] : @[];
        takes[names[i]] = [[SkeletalSceneTake alloc] initWithSlot:i clip:clip timing:timing contactPhases:contacts];
        Require(takes[names[i]] != nil, @"Valid stock timing and contact metadata");
    }
    return takes;
}

static BOOL CheckTimeline(NSDictionary *referenceClips, NSDictionary *candidateClips, NSArray<NSString *> *names,
                          StockPoseRig *a, StockPoseRig *b, SCNNode *model, const SkeletalStockTracks *shape,
                          SCNRenderer *renderer, double *time) {
    SkeletalScenePlayback *reference = [[SkeletalScenePlayback alloc] initWithArmature:a.armature
        takes:Takes(referenceClips, names) scale:1];
    SkeletalScenePlayback *candidate = [[SkeletalScenePlayback alloc] initWithArmature:b.armature
        takes:Takes(candidateClips, names) scale:1];
    Require(reference && candidate, @"Live native and typed motion timelines");
    const SkeletalMotionRequest walk = {@"walk", SkeletalMotionClockDistance, 1, YES, NO, 0, 1.4f};
    const SkeletalMotionRequest run = {@"run", SkeletalMotionClockDistance, 1, YES, NO, 0, 3.8f};
    const SkeletalMotionRequest punch = {@"punch", SkeletalMotionClockNormalized, 1, YES, NO, .24f, 0};
    const SkeletalMotionRequest door = {@"car-entry", SkeletalMotionClockNormalized, 2, NO, NO, .63f, 0};
    const SkeletalMotionRequest seat = {@"seat-driver", SkeletalMotionClockHold, 3, NO, NO, .4f, 0};
    const SkeletalMotionRequest requests[] = {walk, walk, walk, run, punch, walk, run, run, walk, door, seat, walk, walk};
    BOOL within = YES;
    for (NSUInteger i = 0; i < sizeof(requests) / sizeof(*requests); ++i) {
        if (i == 6) {
            [reference setVisible:NO];
            [candidate setVisible:NO];
            Require([candidate suspendPresentation], @"Release the typed actor's presentation in an interrupted fade");
            [b.root removeFromParentNode];
            b = nil;
        } else if (i == 8) {
            b = Mount(model, renderer.scene, shape);
            Require([candidate resumePresentationOnArmature:b.armature], @"Rebind paused interrupted fade on a new stock instance");
            Evaluate(renderer, time);
            within &= ReportPose(@"paused remount", ComparePose(a, b), a);
            [reference setVisible:YES];
            [candidate setVisible:YES];
        }
        Require([reference applyRequest:requests[i] identity:@"stock-pose" deltaTime:1.0/60] &&
                [candidate applyRequest:requests[i] identity:@"stock-pose" deltaTime:1.0/60], @"Advance both common motion timelines");
        NSDictionary *old = reference.animationReceipt, *typed = candidate.animationReceipt;
        BOOL phase = fabs([old[@"phase"] doubleValue] - [typed[@"phase"] doubleValue]) <= 1e-6 &&
            [old[@"transitioning"] isEqual:typed[@"transitioning"]] && [old[@"semantic"] isEqual:typed[@"semantic"]] &&
            [old[@"footContacts"] isEqual:typed[@"footContacts"]];
        within &= phase;
        if (i == 5) Require([typed[@"tracks"] count] == 3, @"All three contributions survive a second interrupted fade");
        if (i == 9 || i == 10) Require([typed[@"tracks"] count] == 1, @"Door and seat changes reset the physical anchor");
        Evaluate(renderer, time);
        if (!b) continue;
        BOOL tracks = CompareTracks(old[@"tracks"], typed[@"tracks"]);
        printf("stock timeline %lu %s phase %s tracks %s\n", (unsigned long)i, requests[i].semantic.UTF8String,
               phase ? "PASS" : "DIFF", tracks ? "PASS" : "DIFF");
        within &= tracks;
        within &= ReportPose([NSString stringWithFormat:@"timeline %lu", (unsigned long)i], ComparePose(a, b), a);
    }
    return within;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 4 || (strcmp(argv[3], "strict") && strcmp(argv[3], "report"))) {
            fprintf(stderr, "Usage: StockPoseTests PEOPLE_DIRECTORY COOKED_DIRECTORY {strict|report}\n");
            return 2;
        }
        NSURL *people = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
        NSURL *cooked = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]] isDirectory:YES];
        NSData *bytes = [NSData dataWithContentsOfURL:[cooked URLByAppendingPathComponent:@"walk.skl"]];
        SkeletalStockTracks shape;
        Require(SkeletalStockTracksOpen(&shape, bytes.bytes, bytes.length, NULL), @"Load the stock SKL1 joint topology");
        NSError *error = nil;
        SCNScene *stock = [SCNScene sceneWithURL:[people URLByAppendingPathComponent:@"player.usdz"] options:nil error:&error];
        Require(stock.rootNode != nil, [NSString stringWithFormat:@"Load the stock player rig (%@)", error]);
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        Require(device != nil, @"Metal device for native SceneKit presentation evaluation");
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene = [SCNScene scene];
        StockPoseRig *a = Mount(stock.rootNode, renderer.scene, &shape);
        StockPoseRig *b = Mount(stock.rootNode, renderer.scene, &shape);
        CheckBinding(a, b);
        NSArray *names = @[@"idle", @"walk", @"run", @"jump", @"punch", @"car-entry", @"seat-driver", @"bench-street"];
        NSDictionary *reference = LoadClips([SkeletalClipLibrary new], people, names);
        NSDictionary *candidate = LoadClips([[SkeletalClipLibrary alloc] initWithStockTracksDirectory:cooked], people, names);
        Require(SkeletalStockClipsFitArmature(candidate.allValues, b.armature), @"Typed stock clips qualify against the real player rig");
        SCNNode *foot = [b.armature childNodeWithName:@"L_Foot" recursively:YES];
        foot.name = @"unmapped";
        Require(!SkeletalStockClipsFitArmature(candidate.allValues, b.armature), @"An incompatible joint name rejects the whole typed set");
        foot.name = @"L_Foot";
        double time = 0;
        Evaluate(renderer, &time);
        BOOL within = CheckSingleClips(reference, candidate, names, a, b, renderer, &time);
        within &= CheckFadeSweep(reference, candidate, names, a, b, renderer, &time);
        within &= CheckCapturedRouteFades(reference, candidate, a, b, renderer, &time);
        within &= CheckTimeline(reference, candidate, names, a, b, stock.rootNode, &shape, renderer, &time);
        puts(within ? "Stock pose parity: PASS" : "Stock pose parity: DIFF");
        return within || !strcmp(argv[3], "report") ? 0 : 1;
    }
}
