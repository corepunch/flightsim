#import "Checks.h"
#import "Skeletal.h"
#import <Metal/Metal.h>
#import <mach/mach.h>
#import <malloc/malloc.h>

static NSHashTable *Identities(void) {
    return [[NSHashTable alloc]initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
}

static void ObserveHeap(const char *stage) {
    const char *path = getenv("HARBOR_229_HEAP_OBSERVER");
    if (!path) return;
    printf("ISOLATED HEAP %s\n", stage);
    fflush(stdout);
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
    task.arguments = @[@(path), [@(getpid()) stringValue], @(stage)];
    HCheck([task launchAndReturnError:NULL]);
    [task waitUntilExit];
    HCheck(task.terminationStatus == 0);
}

static void Sample(const char *stage,id<MTLDevice> device) {
    task_vm_info_data_t info={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)==KERN_SUCCESS);
    malloc_statistics_t stats={0};
    malloc_zone_statistics(NULL,&stats);
    printf("%s physical=%llu heapLive=%zu heapBlocks=%u device=%lu\n",
           stage,(unsigned long long)info.phys_footprint,stats.size_in_use,stats.blocks_in_use,
           (unsigned long)device.currentAllocatedSize);
}

static void Record(NSData *data,NSHashTable *unique,NSUInteger *references) {
    if (!data) return;
    [unique addObject:data];
    ++*references;
}

static NSUInteger Bytes(NSHashTable<NSData *> *data) {
    NSUInteger bytes=0;
    for (NSData *buffer in data) bytes+=buffer.length;
    return bytes;
}

static void Census(const char *stage,NSArray<HSkinnedPerson *> *actors) {
    @autoreleasepool {
        NSHashTable *nodes=Identities(),*bones=Identities(),*skins=Identities(),*geometry=Identities();
        NSHashTable *materials=Identities(),*diffuse=Identities(),*masks=Identities();
        NSHashTable *vertices=Identities(),*indices=Identities(),*influences=Identities(),*buffers=Identities();
        NSHashTable *players=Identities(),*animations=Identities();
        __block NSUInteger vertexRefs=0,indexRefs=0,influenceRefs=0,boneRefs=0,bindMatrices=0;
        for (HSkinnedPerson *actor in actors) {
            for (NSString *key in actor.skeleton.animationKeys) {
                SCNAnimationPlayer *player=[actor.skeleton animationPlayerForKey:key];
                [players addObject:player];
                [animations addObject:player.animation];
            }
            [actor.node enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop) {
                [nodes addObject:node];
                SCNSkinner *skin=node.skinner;
                if (!skin) return;
                [skins addObject:skin];
                boneRefs+=skin.bones.count;
                bindMatrices+=skin.boneInverseBindTransforms.count;
                for (SCNNode *bone in skin.bones) [bones addObject:bone];
                Record(skin.boneWeights.data,influences,&influenceRefs);
                Record(skin.boneIndices.data,influences,&influenceRefs);
                SCNGeometry *mesh=skin.baseGeometry?:node.geometry;
                HCheck(mesh);
                [geometry addObject:mesh];
                for (NSString *semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,
                                              SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticTangent,
                                              SCNGeometrySourceSemanticColor]) {
                    for (SCNGeometrySource *source in [mesh geometrySourcesForSemantic:semantic])
                        Record(source.data,vertices,&vertexRefs);
                }
                for (SCNGeometryElement *element in mesh.geometryElements) Record(element.data,indices,&indexRefs);
                for (SCNMaterial *material in mesh.materials) {
                    [materials addObject:material];
                    if (material.diffuse.contents) [diffuse addObject:material.diffuse.contents];
                    if (material.shaderModifiers.count) {
                        SCNMaterialProperty *mask=[material valueForKey:@"dyeMask"];
                        if (mask.contents) [masks addObject:mask.contents];
                    }
                }
            }];
        }
        for (NSHashTable *group in @[vertices,indices,influences])
            for (NSData *buffer in group) [buffers addObject:buffer];
        printf("%s inventory actors=%lu nodes=%lu bones=%lu boneRefs=%lu bindMatrixRefs=%lu skins=%lu "
               "geometry=%lu materials=%lu diffuseContents=%lu maskContents=%lu "
               "vertexBuffers=%lu/%lu/%lu indexBuffers=%lu/%lu/%lu influenceBuffers=%lu/%lu/%lu "
               "uniquePublicBufferBytes=%lu activePlayers=%lu activeAnimations=%lu\n",stage,
               (unsigned long)actors.count,(unsigned long)nodes.count,(unsigned long)bones.count,
               (unsigned long)boneRefs,(unsigned long)bindMatrices,(unsigned long)skins.count,
               (unsigned long)geometry.count,(unsigned long)materials.count,(unsigned long)diffuse.count,
               (unsigned long)masks.count,(unsigned long)vertices.count,(unsigned long)vertexRefs,(unsigned long)Bytes(vertices),
               (unsigned long)indices.count,(unsigned long)indexRefs,(unsigned long)Bytes(indices),
               (unsigned long)influences.count,(unsigned long)influenceRefs,(unsigned long)Bytes(influences),
               (unsigned long)Bytes(buffers),(unsigned long)players.count,(unsigned long)animations.count);
    }
}

static void Add(NSMutableArray<HSkinnedPerson *> *actors,NSString *look,NSUInteger variant) {
    @autoreleasepool {
        HSkinnedPerson *actor=[HSkinnedPerson make:look clothVariant:variant];
        HCheck(actor.node && actor.clothVariant==variant);
        [actors addObject:actor];
    }
}

static void Drain(void) {
    @autoreleasepool {
        [SCNTransaction flush];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
    }
}

// Keep each import mode in a fresh process. An importer may grow caches
// even when all of the Objective-C objects from the caller have drained.
static NSURL *PeopleDirectory(void) {
    NSURL *directory=nil;
    for (NSURL *root in HDataDirectories()) {
        NSURL *people=[root URLByAppendingPathComponent:@"people"];
        if ([NSFileManager.defaultManager fileExistsAtPath:[people URLByAppendingPathComponent:@"motions.json"].path]) {
            directory=people;
            break;
        }
    }
    HCheck(directory);
    return directory;
}

static NSArray<NSURL *> *RigFiles(NSURL *directory) {
    NSArray<NSURL *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory
                                       includingPropertiesForKeys:nil options:0 error:NULL];
    return [files sortedArrayUsingComparator:^NSComparisonResult(NSURL *a,NSURL *b) {
        return [a.lastPathComponent compare:b.lastPathComponent];
    }];
}

static SkeletalClip *WitnessClip(SkeletalClipLibrary *library, NSURL *url) {
    return [library clipAtURL:url armature:@"Armature" looping:NO blendDuration:.14
                    trackKey:url.URLByDeletingPathExtension.lastPathComponent usesPlayerClock:NO error:NULL];
}

static void ComparePoses(void) {
    NSURL *directory = PeopleDirectory();
    NSArray *cast = [@[@"player"] arrayByAddingObjectsFromArray:HCivilianCast()];
    NSURL *model = [directory URLByAppendingPathComponent:@"player.usdz"];
    SCNScene *scene = [SCNScene sceneWithURL:model options:nil error:NULL];
    SCNNode *source = [scene.rootNode childNodeWithName:@"Armature" recursively:YES];
    SCNNode *reference = SkeletalCloneRig(source), *candidate = SkeletalCloneRig(source);
    SCNNode *parent = source.parentNode;
    HCheck(parent && reference && candidate);
    [source removeFromParentNode];
    [parent addChildNode:reference];
    [parent addChildNode:candidate];
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    HCheck(device);
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene = scene;
    renderer.playing = YES;
    NSURL *walkURL = [directory URLByAppendingPathComponent:@"walk.usdz"];
    NSURL *idleURL = [directory URLByAppendingPathComponent:@"idle.usdz"];
    SkeletalClipLibrary *controlLibrary = [SkeletalClipLibrary new], *trialLibrary = [SkeletalClipLibrary new];
    NSMutableArray<SCNNode *> *controlBones = [NSMutableArray array], *trialBones = [NSMutableArray array];
    [reference enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) { [controlBones addObject:node]; }];
    [candidate enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) { [trialBones addObject:node]; }];
    HCheck(controlBones.count == trialBones.count && controlBones.count >= 38);
    NSUInteger files = 0, checks = 0;
    float maximumDelta = 0, maximumWorldDelta = 0, motion = 0;
    double time = 0;
    for (NSURL *url in RigFiles(directory)) @autoreleasepool {
        if (![url.pathExtension isEqual:@"usdz"] || [cast containsObject:url.URLByDeletingPathExtension.lastPathComponent]) continue;
        NSURL *transitionURL = [url.lastPathComponent isEqual:walkURL.lastPathComponent] ? idleURL : walkURL;
        setenv("SKELETAL_229_CONTROL", "1", 1);
        SkeletalClip *baseline = WitnessClip(controlLibrary, url);
        SkeletalClip *baselineTransition = WitnessClip(controlLibrary, transitionURL);
        unsetenv("SKELETAL_229_CONTROL");
        SkeletalClip *trial = WitnessClip(trialLibrary, url);
        SkeletalClip *trialTransition = WitnessClip(trialLibrary, transitionURL);
        HCheck(baseline && trial && baseline.duration > 0 && baseline.duration == trial.duration);
        HCheck(baselineTransition && trialTransition && baselineTransition.duration > 0 &&
               baselineTransition.duration == trialTransition.duration);
        SkeletalPlayer *a = [[SkeletalPlayer alloc] initWithNode:reference clips:@{@0:baseline, @1:baselineTransition}];
        SkeletalPlayer *b = [[SkeletalPlayer alloc] initWithNode:candidate clips:@{@0:trial, @1:trialTransition}];
        for (int step = 0; step < 12; ++step) @autoreleasepool {
            NSUInteger slot = step >= 4 && step < 8 ? 1 : 0;
            double offset = (slot ? baselineTransition.duration : baseline.duration) * ((step % 4) + .5) / 4.;
            for (SkeletalPlayer *player in @[a,b])
                [player applyFrame:(SkeletalFrame){slot,offset} deltaTime:1./60];
            HCheck(a.isBlending == b.isBlending);
            HCheck([renderer snapshotAtTime:(time += 1./60) withSize:CGSizeMake(24,24)
                         antialiasingMode:SCNAntialiasingModeNone]);
            for (NSUInteger i = 0; i < controlBones.count; ++i) {
                SCNNode *plain = controlBones[i], *compact = trialBones[i];
                HCheck([plain.name isEqual:compact.name] || (!plain.name && !compact.name));
                SCNNode *plainPose = plain.presentationNode, *compactPose = compact.presentationNode;
                // Check the animated joint transforms before parent transforms
                // accumulate floating-point error across the hierarchy.
                simd_float4x4 x = plainPose.simdTransform, y = compactPose.simdTransform;
                simd_float4x4 worldX = plainPose.simdWorldTransform, worldY = compactPose.simdWorldTransform;
                for (int col = 0; col < 4; ++col) {
                    float d = simd_length(x.columns[col] - y.columns[col]);
                    float worldDelta = simd_length(worldX.columns[col] - worldY.columns[col]);
                    HCheck(isfinite(d) && isfinite(worldDelta));
                    maximumDelta = fmaxf(d, maximumDelta);
                    maximumWorldDelta = fmaxf(worldDelta, maximumWorldDelta);
                    motion = fmaxf(motion, simd_length(x.columns[col] - plain.simdTransform.columns[col]));
                }
                ++checks;
            }
        }
        ++files;
    }
    printf("POSE clips=%lu matrixChecks=%lu maxLocalDelta=%.9g maxWorldDelta=%.9g actualLocalMotion=%.9g\n",
           (unsigned long)files, (unsigned long)checks, maximumDelta, maximumWorldDelta, motion);
    fflush(stdout);
    HCheck(files == 39 && checks == files * 12 * controlBones.count && maximumDelta < 1e-6f && motion > .01f);
}

static void Imports(NSString *mode) {
    NSURL *directory = PeopleDirectory();
    NSArray *cast=[@[@"player"] arrayByAddingObjectsFromArray:HCivilianCast()];
    NSArray<NSURL *> *files = RigFiles(directory);
    BOOL modelMode=[mode isEqual:@"models"];
    BOOL rawMode=[mode isEqual:@"raw-clips"];
    NSDictionary *options=rawMode?@{SCNSceneSourceAnimationImportPolicyKey:
        SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase}:nil;
    SkeletalClipLibrary *library=[SkeletalClipLibrary new];
    NSMutableArray *owners=[NSMutableArray arrayWithCapacity:39];
    __weak id firstOwner=nil;
    NSURL *firstURL=nil;
    Drain();
    Sample("before-import",nil);
    ObserveHeap("before-import");
    for (NSURL *url in files) @autoreleasepool {
        if (![url.pathExtension isEqual:@"usdz"]) continue;
        NSString *name=url.URLByDeletingPathExtension.lastPathComponent;
        if ([cast containsObject:name]!=modelMode) continue;
        Sample([[@"before-" stringByAppendingString:name] UTF8String],nil);
        @autoreleasepool {
            NSError *error=nil;
            if (modelMode || rawMode) {
                SCNScene *scene=[SCNScene sceneWithURL:url options:options error:&error];
                HCheck(scene && !error);
                if (modelMode) [owners addObject:scene.rootNode];
                if (!firstURL) firstOwner=modelMode?scene.rootNode:scene;
            } else {
                SkeletalClip *clip=[library clipAtURL:url armature:@"Armature" looping:NO blendDuration:.14
                    trackKey:name usesPlayerClock:NO error:&error];
                HCheck(clip && clip.duration>0 && !error);
                [owners addObject:clip];
                if (!firstURL) firstOwner=clip;
            }
        }
        Drain();
        Sample([[@"after-" stringByAppendingString:name] UTF8String],nil);
        if (!firstURL) firstURL=url;
    }
    HCheck(firstURL);
    Sample("after-all-imports",nil);
    ObserveHeap("after-all-imports");
    [owners removeAllObjects];
    Drain();
    Sample("after-release",nil);
    ObserveHeap("after-release");
    printf("after-release firstOwnerAlive=%d\n",firstOwner!=nil);
    @autoreleasepool {
        NSString *name=firstURL.URLByDeletingPathExtension.lastPathComponent;
        id next=modelMode||rawMode?[SCNScene sceneWithURL:firstURL options:options error:NULL]:
            [library clipAtURL:firstURL armature:@"Armature" looping:NO blendDuration:.14
              trackKey:name usesPlayerClock:NO error:NULL];
        HCheck(next);
        [owners addObject:next];
    }
    Drain();
    Sample("after-reentry",nil);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc==2);
        NSString *mode=@(argv[1]);
        if ([mode isEqual:@"poses"]) { ComparePoses(); return 0; }
        if ([mode isEqual:@"clips"] || [mode isEqual:@"raw-clips"] || [mode isEqual:@"models"]) {
            Imports(mode);
            return 0;
        }
        HCheck([mode isEqual:@"counters"] || [mode isEqual:@"inventory"]);
        // Sample a clean process in counters mode. The public SceneKit
        // accessors can materialize lazy wrappers when enumerating inventory.
        BOOL census=!strcmp(argv[1],"inventory");
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        NSMutableArray<HSkinnedPerson *> *actors=[NSMutableArray arrayWithCapacity:122];
        NSArray<NSString *> *cast=HCivilianCast();
        Drain();
        Sample("no-model",device);
        Add(actors,@"woman",0);
        __weak SCNNode *firstRoot=actors.firstObject.node;
        Drain();
        Sample("first-model",device);
        if (census) Census("first-model",actors);
        Add(actors,@"woman",0);
        Drain();
        Sample("second-same-model",device);
        if (census) Census("second-same-model",actors);
        Add(actors,@"woman",1);
        Drain();
        Sample("same-model-dye",device);
        if (census) Census("same-model-dye",actors);
        Add(actors,@"hoodie",0);
        Drain();
        Sample("distinct-model",device);
        if (census) Census("distinct-model",actors);
        Add(actors,@"player",0);
        // A 122-actor fixture covering every installed appearance and dye.
        // Real scheduled city population and Metal draws use first-frame-memory.
        for (NSUInteger i=0;actors.count<122;++i)
            Add(actors,cast[i%cast.count],(i/cast.count)%4);
        Drain();
        Sample("full-cast",device);
        if (census) Census("full-cast",actors);
        [actors removeAllObjects];
        Drain();
        Sample("teardown",device);
        printf("teardown firstActorRootAlive=%d\n",firstRoot!=nil);
        Add(actors,@"woman",0);
        Drain();
        Sample("return-first-model",device);
        if (census) Census("return-first-model",actors);
    }
    return 0;
}
